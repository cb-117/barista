//! Read ChatGPT limits via Codex's stdio app server. Codex owns the browser and sign-in.
use crate::hooks::write_atomically;
use crate::models::{format_date, now, parse_date, to_json, VERSION};
use crate::usage::{data_dir, CodexLimits};
use serde_json::{json, Map, Value};
use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::path::Path;
use std::process::{Command, Stdio};
use std::time::Duration;

pub const ACCOUNT_LIMITS_FILE: &str = "codex-account-limits.json";

/// Results older than this aren't shown.
pub const MAX_AGE: f64 = 3600.0;

/// The only parts of the response that are saved: it also carries your email and account IDs.
const KEPT: [&str; 3] = ["plan_type", "rate_limit", "credits"];

/// Why a refresh didn't save new limits.
#[derive(Debug, PartialEq, Eq)]
pub enum Skipped {
    NoLogin,
    Expired,
    /// curl couldn't complete the request.
    Unreachable(String),
    /// Anything but HTTP 200 with a JSON object.
    Status(String),
}

impl Skipped {
    /// The exact wording from docs/USAGE.md, shared with the Mac app.
    pub fn message(&self) -> String {
        match self {
            Self::NoLogin => "No Codex login found.".into(),
            Self::Expired => "Codex's login has expired. Open Codex to renew it.".into(),
            Self::Unreachable(detail) => format!("Couldn't reach ChatGPT ({detail})."),
            Self::Status(status) => format!("ChatGPT replied {status}."),
        }
    }
}

pub const UPDATED_MESSAGE: &str = "ChatGPT account limits updated.";

pub fn delete_saved(directory: &Path) {
    let _ = fs::remove_file(directory.join(ACCOUNT_LIMITS_FILE));
}

pub fn refresh() -> Result<(), Skipped> {
    refresh_profile(false)
}

fn provider(follow: bool) -> Result<Command, Skipped> {
    let mut cli = Command::new("codex");
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cli.creation_flags(0x08000000);
    }
    if !follow {
        let home = data_dir().join("codex-profile");
        fs::create_dir_all(&home).map_err(|_| Skipped::NoLogin)?;
        cli.current_dir(&home)
            .env("CODEX_HOME", home)
            .env_remove("OPENAI_API_KEY")
            .env_remove("CODEX_API_KEY")
            .env_remove("CODEX_ACCESS_TOKEN")
            .args(["-c", "cli_auth_credentials_store=\"keyring\""]);
    }
    Ok(cli)
}

pub fn sign_in(logout: bool) -> Result<(), Skipped> {
    let mut child = provider(false)?
        .arg(if logout { "logout" } else { "login" })
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| Skipped::NoLogin)?;
    for _ in 0..900 {
        if let Ok(Some(status)) = child.try_wait() {
            if status.success() {
                if logout {
                    delete_saved(&data_dir());
                }
                return Ok(());
            }
            return Err(Skipped::NoLogin);
        }
        std::thread::sleep(Duration::from_millis(200));
    }
    let _ = child.kill();
    let _ = child.wait();
    Err(Skipped::NoLogin)
}

pub fn refresh_profile(follow: bool) -> Result<(), Skipped> {
    let mut child = provider(follow)?
        .arg("app-server")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| Skipped::NoLogin)?;
    let mut input = child.stdin.take().unwrap();
    let mut output = BufReader::new(child.stdout.take().unwrap());
    let (tx, rx) = std::sync::mpsc::sync_channel(1);
    let thread = std::thread::spawn(move || {
        let read = || -> Option<Value> {
            writeln!(
                input,
                "{}",
                json!({"id":1, "method":"initialize", "params":{"clientInfo":{"name":"barista","title":"Barista","version":VERSION}}})
            )
            .ok()?;
            let mut initialized = false;
            loop {
                let mut line = Vec::new();
                if output.by_ref().take(1048576).read_until(b'\n', &mut line).ok()? == 0 || line.len() >= 1048576 {
                    return None;
                }
                let msg: Value = serde_json::from_slice(&line).ok()?;
                if msg["id"] == 1 && !initialized {
                    if !msg["result"].is_object() {
                        return None;
                    }
                    writeln!(input, "{}", json!({"method":"initialized"})).ok()?;
                    writeln!(input, "{}", json!({"id":2, "method":"account/rateLimits/read"})).ok()?;
                    initialized = true;
                } else if initialized && msg["id"] == 2 {
                    return project(&msg["result"]["rateLimits"]);
                }
            }
        };
        let mut read = read;
        let _ = tx.send(read());
    });
    let response = rx.recv_timeout(Duration::from_secs(15));
    let _ = child.kill();
    let _ = child.wait();
    if response.is_ok() {
        let _ = thread.join();
    }
    let usage = response.ok().flatten().ok_or(Skipped::NoLogin)?;
    save(&data_dir(), &usage, follow).map_err(Skipped::Unreachable)
}

fn project(limits: &Value) -> Option<Value> {
    let mut windows = Map::new();
    for key in ["primary", "secondary"] {
        let row = &limits[key];
        if let Some(used) = row["usedPercent"].as_f64().filter(|p| (0.0..=100.0).contains(p)) {
            windows.insert(
                format!("{key}_window"),
                json!({"used_percent":used,
                "limit_window_seconds":row["windowDurationMins"].as_u64().filter(|m| *m <= 525600).map(|m|m * 60),
                "reset_at":row["resetsAt"].as_u64()}),
            );
        }
    }
    let mut value = json!({"rate_limit":windows,"plan_type":limits["planType"].as_str()});
    if let Some(credits) = limits["credits"].as_object() {
        value["credits"] = json!({"balance":credits.get("balance").and_then(Value::as_str),
            "unlimited":credits.get("unlimited").and_then(Value::as_bool)});
    } else if windows.is_empty() {
        return None;
    }
    Some(value)
}

/// Saves the limits in a response, and nothing else from it.
fn save(directory: &Path, usage: &Value, follow: bool) -> Result<(), String> {
    fs::create_dir_all(directory).map_err(|e| e.to_string())?;
    let mut kept = Map::new();
    for key in KEPT {
        if let Some(value) = usage.get(key) {
            kept.insert(key.into(), value.clone());
        }
    }
    let record = json!({"observedAt": format_date(now()), "usage": kept,"follow":follow});
    write_atomically(&directory.join(ACCOUNT_LIMITS_FILE), to_json(&record).as_bytes()).map_err(|e| e.to_string())
}

pub fn selected(directory: &Path, now: f64, logged: Option<CodexLimits>) -> (Option<CodexLimits>, bool) {
    let account = read(directory, now);
    let path = directory.join(ACCOUNT_LIMITS_FILE);
    let follow = match fs::read(path) {
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => true,
        result => result
            .ok()
            .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
            .is_some_and(|v| v["follow"] == true),
    };
    if follow {
        crate::usage::newest_codex_limits(account, logged)
    } else {
        (account, true)
    }
}

/// The last saved account limits, unless older than an hour.
pub fn read(directory: &Path, now: f64) -> Option<CodexLimits> {
    let value: Value = serde_json::from_slice(&fs::read(directory.join(ACCOUNT_LIMITS_FILE)).ok()?).ok()?;
    let observed_at = value.get("observedAt").and_then(Value::as_str).and_then(parse_date)?;
    if now - observed_at > MAX_AGE {
        return None;
    }
    Some(limits(value.get("usage").filter(|u| u.is_object())?, observed_at))
}

/// A usage response in the shape Codex's logs report limits in, per docs/USAGE.md. The endpoint
/// is undocumented, so every field is optional.
pub fn limits(usage: &Value, observed_at: f64) -> CodexLimits {
    let window = |key: &str| {
        let window = usage.get("rate_limit")?.get(key).filter(|w| w.is_object())?;
        let used = window.get("used_percent").and_then(Value::as_f64)?;
        let minutes = window
            .get("limit_window_seconds")
            .and_then(Value::as_f64)
            .map(|seconds| (seconds / 60.0).round())
            .filter(|minutes| *minutes >= 1.0)
            .map(|minutes| minutes as u64);
        Some(json!({
            "used_percent": used,
            "window_minutes": minutes,
            "resets_at": window.get("reset_at").and_then(Value::as_f64),
        }))
    };
    CodexLimits {
        observed_at,
        primary: window("primary_window"),
        secondary: window("secondary_window"),
        plan: usage.get("plan_type").and_then(Value::as_str).map(String::from),
        credits: usage.get("credits").filter(|c| c.is_object()).cloned(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn provider_payload_is_minimized() {
        let result = project(&json!({"primary":{"usedPercent":42,"windowDurationMins":300,"account":"private"},
            "credits":{"balance":"2","id":"private"}}))
        .unwrap();
        assert!(!result.to_string().contains("private"));
        assert_eq!(result["rate_limit"]["primary_window"]["limit_window_seconds"], 18000);
        assert!(project(&json!({"primary":{"usedPercent":101}})).is_none());
    }

    #[test]
    fn windows_plan_and_credits_come_from_the_response() {
        let usage = json!({
            "plan_type": "plus",
            "rate_limit": {
                "primary_window": {"used_percent": 20, "limit_window_seconds": 18000, "reset_at": 4102444800u64},
                "secondary_window": {"used_percent": 41.5, "limit_window_seconds": 604800, "reset_at": 4102531200u64}
            },
            "credits": {"has_credits": true, "unlimited": false, "balance": "1200.0000000000"}
        });
        let limits = limits(&usage, 5.0);
        assert_eq!(limits.observed_at, 5.0);
        assert_eq!(limits.plan.as_deref(), Some("plus"));
        assert_eq!(
            limits.primary,
            Some(json!({"used_percent": 20.0, "window_minutes": 300, "resets_at": 4102444800.0}))
        );
        assert_eq!(limits.secondary.as_ref().unwrap()["window_minutes"], 10080);
        assert_eq!(limits.credits.as_ref().unwrap()["balance"], "1200.0000000000");
    }

    #[test]
    fn every_field_is_optional() {
        let usage = json!({"rate_limit": {
            "primary_window": {"used_percent": 7, "limit_window_seconds": 0},
            "secondary_window": {"limit_window_seconds": 604800, "reset_at": 1}
        }, "credits": "none"});
        let limits = super::limits(&usage, 0.0);
        assert_eq!(
            limits.primary,
            Some(json!({"used_percent": 7.0, "window_minutes": null, "resets_at": null}))
        );
        // A window without a numeric used_percent isn't one.
        assert_eq!((limits.secondary, limits.plan, limits.credits), (None, None, None));
        let empty = super::limits(&json!({}), 0.0);
        assert_eq!((empty.primary, empty.secondary), (None, None));
    }

    #[test]
    fn only_limits_are_saved_and_stale_results_are_ignored() {
        let directory = std::env::temp_dir().join(format!("barista-codex-account-{}", crate::models::new_id()));
        let response = json!({
            "user_id": "user-123", "account_id": "acct-1", "email": "someone@example.com", "plan_type": "plus",
            "rate_limit": {"primary_window": {"used_percent": 20, "limit_window_seconds": 18000, "reset_at": 4102444800u64}},
            "credits": {"balance": "5", "unlimited": false}, "promo": null
        });
        save(&directory, &response, false).unwrap();
        let saved = fs::read_to_string(directory.join(ACCOUNT_LIMITS_FILE)).unwrap();
        for private in ["user-123", "acct-1", "someone@example.com", "promo"] {
            assert!(!saved.contains(private), "{private} must not be saved");
        }
        let value: Value = serde_json::from_str(&saved).unwrap();
        let keys: Vec<&String> = value["usage"].as_object().unwrap().keys().collect();
        assert_eq!(keys, ["credits", "plan_type", "rate_limit"]);
        let fresh = read(&directory, now()).expect("fresh result");
        assert_eq!(fresh.plan.as_deref(), Some("plus"));
        assert!(read(&directory, fresh.observed_at + MAX_AGE + 1.0).is_none());
        delete_saved(&directory);
        assert!(read(&directory, now()).is_none());
        let _ = fs::remove_dir_all(directory);
    }
}
