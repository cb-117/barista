//! Shared presentation policy for the tray, Windows panel and dashboard.
use crate::{cli_path, menu::Entry, AgentStatus, App};
use barista_core::{
    hooks::HookAgent,
    mcp::{self, insights, insights::prompts},
};
use serde_json::{json, Value};
use std::sync::atomic::{AtomicU64, Ordering};

/// Goes up when saved prompts are cleared, so an open dashboard drops what it already loaded.
static PROMPTS: AtomicU64 = AtomicU64::new(0);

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
        "dashboard" | "sessions" | "agents" | "usage" | "limits" | "spend" | "models" | "projects" | "history" | "prompts" | "health"
    )
}

#[cfg(any(windows, test))]
pub fn sanitize(data: Value, privacy: bool) -> Value {
    filtered(data, privacy, false)
}
/// A project ID that means nothing outside this run of Barista. Projects with no folder stay null.
fn opaque(project: &Value) -> Value {
    static SALT: std::sync::LazyLock<std::hash::RandomState> = std::sync::LazyLock::new(Default::default);
    project.as_str().map_or(Value::Null, |path| {
        json!(format!("p{:016x}", std::hash::BuildHasher::hash_one(&*SALT, path)))
    })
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
        // Positions change as projects overtake each other, so an ID follows the project itself.
        for (i, row) in period["projects"].as_array_mut().into_iter().flatten().enumerate() {
            if privacy || !paths {
                row["project"] = opaque(&row["project"]);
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
    dashboard(state, usage, true, state.prefs.privacy_mode)
}
/// `private` keeps a dashboard opened from a window in its own privacy view hidden too.
pub fn browser_report(state: &App, usage: &Value, private: bool) -> Value {
    dashboard(state, usage, false, private || state.prefs.privacy_mode)
}
fn dashboard(state: &App, usage: &Value, paths: bool, privacy: bool) -> Value {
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
    data["desktop"] = json!({"index":index,"privacy":privacy,"prompts":prompts_revision(),"awake":state.session.is_active(),"agents":agents,"sessions":sessions,"capacity":insights::capacity(&health),"health":health});
    data
}

/// Changes each time saved prompts are cleared, always with the app locked.
pub fn prompts_revision() -> u64 {
    PROMPTS.load(Ordering::Relaxed)
}

/// What the dashboard's Prompts screen shows. Reads logs, so call it off the tray thread. Privacy
/// mode and clearing are checked again afterwards, in case either happened meanwhile.
pub fn prompts_message(app: &crate::Shared, private: bool) -> Value {
    loop {
        let revision = prompts_revision();
        let hidden = private || crate::lock(app).prefs.privacy_mode;
        let mut message = if hidden { json!({"rows":[]}) } else { prompts::history() };
        // Clearing holds this lock, so what was read is current if the revision still matches.
        let state = crate::lock(app);
        if revision != prompts_revision() {
            continue;
        }
        if state.prefs.privacy_mode {
            message = json!({"rows":[]});
        }
        message["type"] = json!("prompts");
        message["revision"] = json!(revision);
        return message;
    }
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
    vec![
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
                .chain([
                    Entry::Separator,
                    Entry::Submenu {
                        text: "Clear saved prompts".into(),
                        enabled: true,
                        children: vec![action("clear-prompts", "Delete all prompts Barista saved")],
                    },
                ])
                .collect(),
        },
        switch("toggle:privacy", "Privacy mode", p.privacy_mode),
        switch("toggle:focus", "Mute routine notifications", p.focus_mode),
        switch("toggle:quiet", "Quiet hours · 22:00 to 07:00", p.quiet_nights),
        if crate::muted(p) {
            action("unmute", "Resume notifications")
        } else {
            action("mute", "Mute notifications for 1 hour")
        },
        Entry::Submenu {
            text: "Session notifications".into(),
            enabled: p.notifications_enabled,
            children: vec![
                switch("toggle:agent-ends", "Completed agent tasks", p.notify_agent_ends),
                switch("toggle:timer-warnings", "Five minutes before a timer ends", p.timer_warnings),
                switch("toggle:workload-alerts", "Usage spikes and busy agents", p.workload_alerts),
            ],
        },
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
    ]
}

pub fn handle(state: &mut App, command: &str, arg: &str) -> bool {
    if state.ephemeral {
        return false;
    }
    match command {
        "toggle" => {
            let p = &mut state.prefs;
            match arg {
                "privacy" => p.privacy_mode = !p.privacy_mode,
                "compact" => p.compact_panel = !p.compact_panel,
                "focus" => p.focus_mode = !p.focus_mode,
                "quiet" => p.quiet_nights = !p.quiet_nights,
                "agent-ends" => p.notify_agent_ends = !p.notify_agent_ends,
                "timer-warnings" => p.timer_warnings = !p.timer_warnings,
                "workload-alerts" => p.workload_alerts = !p.workload_alerts,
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
        "mute" | "unmute" => {
            state.prefs.mute_until = if command == "mute" {
                barista_core::models::now() + 3600.0
            } else {
                0.0
            };
            state.save();
        }
        "extend-timer" => {
            // From a reminder: only the timer it was about, not one you started since.
            if state.session.manual_session().is_some_and(|timer| timer.id == arg) {
                state.session.add_time(900.0);
            }
        }
        "clear-prompts" => {
            let cleared = prompts::clear_saved();
            PROMPTS.fetch_add(1, Ordering::Relaxed);
            state.notice = Some(match cleared {
                Ok(()) => "Deleted the prompts Barista saved.".into(),
                Err(_) => "Could not delete saved prompts. Check access to Barista’s data folder.".into(),
            });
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
