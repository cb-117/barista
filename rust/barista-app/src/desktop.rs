//! Shared presentation policy for the tray, Windows panel and dashboard.
use crate::{cli_path, lock, menu::Entry, AgentStatus, App, LimitsAccount, Shared};
use barista_core::{
    hooks::HookAgent,
    mcp::{self, insights, insights::prompts},
};
use serde_json::{json, Value};

const POLICIES: [(&str, &str); 4] = [
    ("system", "Read system health"),
    ("usage", "Read usage"),
    ("prompts", "Read prompts"),
    ("sessionControl", "Control own sessions"),
];

pub fn registration(agent: HookAgent) -> &'static str {
    mcp::config::status(agent, &cli_path().to_string_lossy())
}

#[cfg(windows)]
pub fn valid_view(view: &str) -> bool {
    matches!(
        view,
        "dashboard" | "sessions" | "agents" | "usage" | "limits" | "spend" | "models" | "projects" | "history" | "health"
    )
}

pub fn sanitize(data: Value, privacy: bool) -> Value {
    filtered(data, privacy, false)
}
fn filtered(mut data: Value, privacy: bool, paths: bool) -> Value {
    data["privacy"] = json!(privacy);
    for period in data["periods"].as_array_mut().into_iter().flatten() {
        if privacy {
            period["models"] = json!([]);
            for agent in period["agents"].as_array_mut().into_iter().flatten() {
                agent["models"] = json!([]);
            }
        }
        for (i, row) in period["projects"].as_array_mut().into_iter().flatten().enumerate() {
            if privacy || !paths {
                row["project"] = json!(format!("p{i}"));
                row["anonymous"] = json!(true);
            }
            if privacy {
                row["name"] = json!(format!("Project {}", i + 1));
                row["models"] = json!([]);
            }
        }
    }
    data
}

#[cfg(windows)]
pub fn report(state: &App, usage: &Value) -> Value {
    dashboard(state, usage, true)
}
pub fn browser_report(state: &App, usage: &Value) -> Value {
    dashboard(state, usage, false)
}
fn dashboard(state: &App, usage: &Value, paths: bool) -> Value {
    let privacy = state.prefs.privacy_mode;
    let mut data = filtered(usage.clone(), privacy, paths);
    let mut index = data["desktopIndex"].take();
    if privacy && index.is_object() {
        index["models"] = json!([]);
    }
    let health = insights::health();
    let sessions: Vec<_> = state
        .session
        .sessions()
        .iter()
        .map(|s| {
            json!({
                "title": if privacy {"Task"} else { &s.title },"source":s.source.as_str(),
                "startedAt":s.started_at,"expiresAt":s.expires_at,"progress":s.progress
            })
        })
        .collect();
    let agents:Vec<_>=state.agents.iter().map(|(a,status)|json!({
        "name":a.display_name(),"mcp":registration(*a),
        "hooks":match status { AgentStatus::Connected=>"connected",AgentStatus::Moved=>"stale",AgentStatus::NotFound=>"notFound",AgentStatus::Disconnected=>"missing"}
    })).collect();
    data["desktop"] = json!({"index":index,"privacy":privacy,"awake":state.session.is_active(),"agents":agents,"sessions":sessions,"capacity":insights::capacity(&health),"health":health});
    data
}

fn action(id: &str, text: &str) -> Entry {
    Entry::Item {
        id: id.into(),
        text: text.into(),
        enabled: true,
    }
}
fn switch(id: &str, text: &str, checked: bool) -> Entry {
    Entry::Check {
        id: id.into(),
        text: text.into(),
        checked,
    }
}
pub fn settings(state: &App) -> Vec<Entry> {
    let p = &state.prefs;
    let policy = mcp::permissions();
    let capture = prompts::Capture::load();
    let mut clients = Vec::new();
    for a in HookAgent::SUPPORTED {
        let status = registration(a);
        if status == "unsupported" {
            continue;
        }
        let (key, title) = match status {
            "connected" => ("mcp-disconnect", "Disconnect"),
            "stale" => ("mcp-connect", "Repair"),
            _ => ("mcp-connect", "Connect"),
        };
        clients.push(action(&format!("{key}:{}", a.name()), &format!("{} · {title}", a.display_name())));
    }
    clients.push(Entry::Separator);
    for (key, title) in POLICIES {
        clients.push(switch(&format!("policy:{key}"), title, policy[key] == true));
    }
    let mut entries = vec![
        Entry::Submenu {
            text: "MCP connections and access".into(),
            enabled: true,
            children: clients,
        },
        Entry::Submenu {
            text: "Save prompts locally".into(),
            enabled: true,
            children: HookAgent::SUPPORTED
                .into_iter()
                .map(|agent| {
                    switch(
                        &format!("toggle:save-prompts:{}", agent.name()),
                        agent.display_name(),
                        capture.enabled(agent),
                    )
                })
                .collect(),
        },
        switch("toggle:privacy", "Privacy mode", p.privacy_mode),
        switch("toggle:focus", "Mute routine notifications", p.focus_mode),
        switch("toggle:quiet", "Quiet hours · 22:00 to 07:00", p.quiet_nights),
        switch("toggle:schedule", "Keep awake during work hours", p.schedule.enabled),
        switch(
            "toggle:schedule-display",
            "Keep display on during work hours",
            p.schedule.keep_display_awake,
        ),
        Entry::Submenu {
            text: "Work hours · weekdays".into(),
            enabled: true,
            children: vec![
                action("hours:8", "08:00 to 17:00"),
                action("hours:9", "09:00 to 18:00"),
                action("hours:10", "10:00 to 19:00"),
            ],
        },
        action("until:1020", "Keep awake until 17:00"),
        switch("toggle:follow", "Follow existing Codex login", p.follow_codex),
    ];
    if !p.follow_codex {
        entries.push(action("chatgpt:login", "Sign in to ChatGPT for Barista"));
        entries.push(action("chatgpt:logout", "Sign out of Barista’s ChatGPT profile"));
    }
    entries
}

pub fn handle(state: &mut App, app: &Shared, command: &str, arg: &str) -> bool {
    if state.ephemeral {
        return false;
    }
    match command {
        "toggle" => {
            let p = &mut state.prefs;
            match arg {
                "follow" => {
                    let account = LimitsAccount::ChatGpt;
                    if state.account_fetching.contains(&account) {
                        state.notice = Some("Wait for the current account refresh to finish.".into());
                        return true;
                    }
                    p.follow_codex = !p.follow_codex;
                    p.codex_account_limits = p.follow_codex;
                    account.forget();
                    state.usage = None;
                    state.usage_panel = None;
                    let app = app.clone();
                    std::thread::spawn(move || {
                        crate::fetch_account(&app, account, true);
                        crate::refresh_usage(&app, std::time::Duration::ZERO);
                    });
                }
                "privacy" => p.privacy_mode = !p.privacy_mode,
                "compact" => p.compact_panel = !p.compact_panel,
                "focus" => p.focus_mode = !p.focus_mode,
                "quiet" => p.quiet_nights = !p.quiet_nights,
                "schedule" => {
                    p.schedule.enabled = !p.schedule.enabled;
                    p.schedule.paused_until = None;
                }
                "schedule-display" => p.schedule.keep_display_awake = !p.schedule.keep_display_awake,
                key if key.starts_with("save-prompts:") => {
                    let Some(agent) = HookAgent::parse(&key["save-prompts:".len()..]) else {
                        return true;
                    };
                    if prompts::Capture::toggle(agent).is_err() {
                        state.notice = Some("Could not update prompt settings. Check prompt-settings.json.".into());
                    }
                    return true;
                }
                _ => return false,
            }
            state.tick_schedule();
            state.save();
        }
        "hours" => {
            let Ok(hour @ 8..=10) = arg.parse::<u16>() else { return true };
            let schedule = &mut state.prefs.schedule;
            schedule.rules = vec![crate::automations::Rule {
                days: vec![2, 3, 4, 5, 6],
                start: hour * 60,
                end: (hour + 9) * 60,
            }];
            schedule.paused_until = None;
            state.tick_schedule();
            state.save();
        }
        "until" => {
            if let Ok(minute) = arg.parse::<u16>() {
                if let Err(e) = crate::automations::until(&mut state.session, minute) {
                    state.notice = Some(e.to_string());
                }
            }
        }
        "hold-app" => {
            if let Ok(pid) = arg.parse::<i32>() {
                if let Err(e) = crate::automations::hold_app(&mut state.session, pid, None, state.prefs.keep_display_awake) {
                    state.notice = Some(e.to_string());
                }
            }
        }
        "mcp-connect" | "mcp-disconnect" => {
            let Some(agent) = HookAgent::parse(arg) else { return true };
            let path = cli_path();
            let apply = if command == "mcp-connect" {
                mcp::config::install
            } else {
                mcp::config::uninstall
            };
            state.notice = Some(match apply(agent, &path.to_string_lossy()) {
                Ok(()) => format!("Restart {} to apply MCP changes.", agent.display_name()),
                Err(_) => "Could not safely update MCP settings. Check the existing registration.".into(),
            });
        }
        "policy" if POLICIES.iter().any(|(k, _)| *k == arg) => {
            let mut policy = mcp::permissions();
            policy[arg] = json!(policy[arg] != true);
            let dir = barista_core::usage::data_dir();
            if std::fs::create_dir_all(&dir).is_err()
                || barista_core::hooks::write_atomically(&dir.join("mcp-permissions.json"), policy.to_string().as_bytes()).is_err()
            {
                state.notice = Some("Could not save MCP access.".into());
            }
        }
        "chatgpt" if !state.prefs.follow_codex && matches!(arg, "login" | "logout") => {
            let account = LimitsAccount::ChatGpt;
            if !state.account_fetching.insert(account) {
                state.notice = Some("An account operation is already in progress.".into());
                return true;
            }
            let app = app.clone();
            let logout = arg == "logout";
            std::thread::spawn(move || {
                let ok = barista_core::codex_account::sign_in(logout).is_ok();
                let mut state = lock(&app);
                state.account_fetching.remove(&account);
                if !ok {
                    state.notice = Some("Check that Codex is installed and sign-in completed.".into());
                    return;
                }
                state.notice = Some(if logout { "Signed out." } else { "Signed in to ChatGPT." }.into());
                drop(state);
                crate::set_account_limits(&app, account, !logout);
            });
        }
        _ => return false,
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn privacy_is_applied_before_sending_data_to_the_page() {
        let report = json!({"periods":[{"projects":[{"name":"Sensitive","project":"/Sensitive","models":[{"model":"Sensitive"}]}],"agents":[{"models":[{"model":"Sensitive"}]}]}]});
        let masked = sanitize(report, true);
        assert!(!masked.to_string().contains("Sensitive"));
        assert_eq!(masked["periods"][0]["projects"][0]["name"], "Project 1");
    }
}
