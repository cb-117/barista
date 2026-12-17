//! Read the plan status supplied by Claude Code. Authentication belongs to Claude Code.
use crate::models::parse_date;
use serde_json::Value;
use std::path::Path;

pub const UPDATED_MESSAGE: &str = "Claude Code limits refreshed.";
pub struct Unavailable;
impl Unavailable {
    pub fn message(&self) -> String {
        "Run Claude Code with the Barista status line to report limits.".into()
    }
}

pub fn refresh() -> Result<(), Unavailable> {
    crate::usage::read_claude_status_limits(&crate::usage::data_dir())
        .map(|_| ())
        .ok_or(Unavailable)
}

pub fn delete_saved(directory: &Path) {
    let _ = std::fs::remove_file(directory.join("claude-account-limits.json"));
}

fn date(value: &Value) -> Option<f64> {
    value.as_str().and_then(parse_date)
}

/// One limit window from a usage response.
#[derive(Debug, PartialEq)]
pub struct AccountWindow {
    pub id: String,
    pub label: String,
    pub minutes: Option<u64>,
    pub used: f64,
    pub resets_at: Option<f64>,
    /// Extra usage: (used, limit) in US dollars.
    pub money: Option<(f64, f64)>,
}

fn window(id: impl Into<String>, label: impl Into<String>, minutes: Option<u64>, used: f64, resets_at: Option<f64>) -> AccountWindow {
    AccountWindow {
        id: id.into(),
        label: label.into(),
        minutes,
        used,
        resets_at,
        money: None,
    }
}

/// The windows in a usage response, per docs/USAGE.md.
pub fn windows(usage: &Value) -> Vec<AccountWindow> {
    let mut result = Vec::new();
    if let Some(limits) = usage.get("limits").and_then(Value::as_array) {
        for limit in limits {
            let Some(kind) = limit.get("kind").and_then(Value::as_str) else {
                continue;
            };
            let Some(percent) = limit.get("percent").and_then(Value::as_f64) else {
                continue;
            };
            let resets = date(&limit["resets_at"]);
            let (id, label, minutes) = match kind {
                // Same ids as Claude Code's status line (0.0.8), so scripts keep working.
                "session" => ("five_hour".to_string(), "Session".to_string(), Some(300)),
                "weekly_all" => ("seven_day".to_string(), "Weekly".to_string(), Some(10080)),
                "weekly_scoped" => {
                    let scope = &limit["scope"];
                    let name = scope["model"]["display_name"]
                        .as_str()
                        .or_else(|| scope["surface"].as_str())
                        .unwrap_or("Scoped")
                        .to_string();
                    (
                        format!("seven_day_{}", name.to_lowercase().replace(' ', "_")),
                        format!("Weekly · {name}"),
                        Some(10080),
                    )
                }
                other => (other.to_string(), other.replace('_', " "), None),
            };
            result.push(window(id, label, minutes, percent, resets));
        }
    } else {
        for (key, id, label, minutes) in [
            ("five_hour", "five_hour", "Session", 300u64),
            ("seven_day", "seven_day", "Weekly", 10080),
        ] {
            let entry = &usage[key];
            if let Some(used) = entry.get("utilization").and_then(Value::as_f64) {
                result.push(window(id, label, Some(minutes), used, date(&entry["resets_at"])));
            }
        }
    }
    let spend = &usage["spend"];
    if spend["enabled"].as_bool() == Some(true) {
        let money = |v: &Value| -> Option<f64> {
            let minor = v.get("amount_minor")?.as_f64()?;
            let exponent = v.get("exponent").and_then(Value::as_i64).unwrap_or(2);
            Some(minor / 10f64.powi(exponent as i32))
        };
        let used = money(&spend["used"]).unwrap_or(0.0);
        let limit = money(&spend["limit"]).unwrap_or(0.0);
        let percent = spend["percent"].as_f64().unwrap_or(0.0);
        result.push(AccountWindow {
            money: Some((used, limit)),
            ..window("extra_usage", "Extra usage", None, percent, None)
        });
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    use serde_json::json;
    #[test]
    fn windows_follow_the_limits_list() {
        let usage = json!({
            "limits": [
                {"kind": "session", "percent": 24, "resets_at": "2100-01-01T23:39:59.555573+00:00"},
                {"kind": "weekly_all", "percent": 8, "resets_at": "2100-01-08T13:59:59+00:00"},
                {"kind": "weekly_scoped", "percent": 0, "resets_at": null, "scope": {"model": {"display_name": "Claude Fable"}}},
                {"kind": "daily_thing", "percent": 3}
            ],
            "spend": {"enabled": true, "percent": 5, "used": {"amount_minor": 1250, "exponent": 2}, "limit": {"amount_minor": 25000, "exponent": 2}}
        });
        let windows = windows(&usage);
        let ids: Vec<&str> = windows.iter().map(|w| w.id.as_str()).collect();
        assert_eq!(
            ids,
            ["five_hour", "seven_day", "seven_day_claude_fable", "daily_thing", "extra_usage"]
        );
        assert_eq!(windows[0].label, "Session");
        assert_eq!(windows[0].minutes, Some(300));
        assert_eq!(windows[0].used, 24.0);
        assert!(windows[0].resets_at.is_some());
        assert_eq!(windows[2].label, "Weekly · Claude Fable");
        assert_eq!(windows[3].label, "daily thing");
        assert_eq!(windows[3].minutes, None);
        assert_eq!(windows[4].money, Some((12.5, 250.0)));
    }

    #[test]
    fn windows_fall_back_to_utilization() {
        let usage = json!({"five_hour": {"utilization": 24.0, "resets_at": "2100-01-01T00:00:00Z"}, "seven_day": {"utilization": 8.0}, "spend": {"enabled": false}});
        let windows = windows(&usage);
        assert_eq!(windows.len(), 2);
        assert_eq!((windows[0].id.as_str(), windows[0].used), ("five_hour", 24.0));
        assert_eq!((windows[1].id.as_str(), windows[1].minutes), ("seven_day", Some(10080)));
    }

    #[test]
    fn unnamed_scopes_and_messages() {
        let usage = json!({"limits": [{"kind": "weekly_scoped", "percent": 1, "scope": {}}]});
        let windows = windows(&usage);
        assert_eq!(
            (windows[0].id.as_str(), windows[0].label.as_str()),
            ("seven_day_scoped", "Weekly · Scoped")
        );
    }
}
