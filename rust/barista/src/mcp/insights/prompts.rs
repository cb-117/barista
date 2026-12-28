use super::*;
use crate::hooks::HookAgent;
use std::{collections::HashMap, hash::BuildHasher};
use std::{
    fs,
    io::{BufRead, BufReader},
    path::{Path, PathBuf},
};

/// `.jsonl` files changed since `since`; an older file can't hold a newer prompt.
fn logs(path: &Path, files: &mut Vec<PathBuf>, since: f64, depth: usize) {
    if depth > 10 {
        return;
    }
    for e in fs::read_dir(path).into_iter().flatten().flatten() {
        let Ok(t) = e.file_type() else { continue };
        if t.is_file() && e.path().extension().is_some_and(|s| s == "jsonl") {
            let changed = e.metadata().ok().and_then(|m| m.modified().ok());
            let changed = changed.and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok());
            if changed.is_none_or(|t| t.as_secs_f64() >= since) {
                files.push(e.path());
            }
        } else if t.is_dir() && e.file_name() != "subagents" {
            logs(&e.path(), files, since, depth + 1)
        }
    }
}

fn extract(agent: &str, row: &Value, cwd: &mut String) -> Option<String> {
    match agent {
        "saved" => Some(row["text"].as_str()?.to_owned()),
        "claude" if row["type"] == "user" && row["isMeta"] != true => {
            *cwd = row["cwd"].as_str().unwrap_or_default().to_owned();
            let content = &row["message"]["content"];
            if let Some(text) = content.as_str() {
                return Some(text.to_owned());
            }
            // A prompt can carry images or files. A tool's reply is not a prompt, even with text beside it.
            let parts = rows(content);
            if parts.iter().any(|part| part["type"] == "tool_result") {
                return None;
            }
            let text: Vec<_> = parts
                .iter()
                .filter(|part| part["type"] == "text")
                .filter_map(|part| part["text"].as_str())
                .collect();
            Some(text.join("\n"))
        }
        "codex" => {
            let p = &row["payload"];
            if row["type"] == "turn_context" || row["type"] == "session_meta" {
                if let Some(dir) = p["cwd"].as_str() {
                    *cwd = dir.to_owned();
                }
            }
            if row["type"] != "response_item" || p["type"] != "message" || p["role"] != "user" {
                return None;
            }
            Some(
                rows(&p["content"])
                    .iter()
                    .filter(|v| v["type"] == "input_text")
                    .filter_map(|v| v["text"].as_str())
                    .collect::<Vec<_>>()
                    .join("\n"),
            )
        }
        _ => None,
    }
}

pub fn recent(args: &Value) -> Vec<Value> {
    collect(args, 2000)
}

/// The dashboard's Prompts screen: the newest prompts of the last 30 days, at most 1,000 of them or
/// about 6 MB of text, and whether older ones were left out.
pub fn history() -> Value {
    bounded(collect(&json!({"days":30}), 20000), 1000, 6_000_000)
}

fn bounded(mut rows: Vec<Value>, limit: usize, mut bytes: usize) -> Value {
    let fits = rows
        .iter()
        .take(limit)
        .take_while(|row| {
            let size = row["text"].as_str().map_or(0, str::len);
            let fits = size <= bytes;
            bytes = bytes.saturating_sub(size);
            fits
        })
        .count();
    let more = fits < rows.len();
    rows.truncate(fits);
    json!({"rows":rows,"more":more})
}

/// Deletes the prompts Barista saved. Claude Code's and Codex's own logs aren't touched.
pub fn clear_saved() -> std::io::Result<()> {
    clear_in(&usage::data_dir())
}

fn clear_in(dir: &Path) -> std::io::Result<()> {
    match fs::remove_file(dir.join("prompts.jsonl")) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e),
        _ => Ok(()),
    }
}

fn collect(args: &Value, cap: usize) -> Vec<Value> {
    let since = now() - args["days"].as_f64().unwrap_or(7.0) * 86400.0;
    let search = args["search"].as_str().unwrap_or_default().to_lowercase();
    let mut results = vec![];
    let hash = std::collections::hash_map::RandomState::new();
    for agent in ["saved", "claude", "codex"] {
        let mut paths = vec![];
        if agent == "saved" {
            paths.push(usage::data_dir().join("prompts.jsonl"));
        } else {
            // Codex moves a conversation's log when you archive it.
            let (key, folder, subdirs): (_, _, &[&str]) = if agent == "claude" {
                ("CLAUDE_CONFIG_DIR", ".claude", &["projects"])
            } else {
                ("CODEX_HOME", ".codex", &["sessions", "archived_sessions"])
            };
            let base = std::env::var_os(key)
                .filter(|d| !d.is_empty())
                .map(PathBuf::from)
                .or_else(|| dirs::home_dir().map(|home| home.join(folder)));
            for subdir in subdirs {
                if let Some(base) = &base {
                    logs(&base.join(subdir), &mut paths, since, 0);
                }
            }
        }
        for path in paths {
            if !fs::symlink_metadata(&path).is_ok_and(|m| m.is_file()) {
                continue;
            }
            let Ok(file) = fs::File::open(path) else { continue };
            let mut cwd = String::new();
            for line in BufReader::new(file).lines().map_while(Result::ok) {
                let Ok(row) = serde_json::from_str::<Value>(&line) else { continue };
                let Some(text) = extract(agent, &row, &mut cwd) else { continue };
                let Some(at) = row[if agent == "saved" { "date" } else { "timestamp" }]
                    .as_str()
                    .and_then(parse_date)
                else {
                    continue;
                };
                let text = text.trim();
                if at < since
                    || text.is_empty()
                    || ["<", "# AGENTS.md", "[Request interrupted", "Caveat:"]
                        .iter()
                        .any(|p| text.starts_with(p))
                {
                    continue;
                }
                let author = if agent == "saved" {
                    row["agent"].as_str().unwrap_or_default()
                } else {
                    agent
                };
                if args["agent"].is_string() && args["agent"] != author {
                    continue;
                }
                let dir = if agent == "saved" {
                    row["project"].as_str().unwrap_or_default()
                } else {
                    &cwd
                };
                let project = Path::new(dir).file_name().and_then(|n| n.to_str());
                if !text.to_lowercase().contains(&search) && !project.unwrap_or_default().to_lowercase().contains(&search) {
                    continue;
                }
                results.push((
                    at,
                    agent == "saved",
                    hash.hash_one((author, project, text)),
                    json!({"agent":author,"date":format_date(at),"text":text.chars().take(cap).collect::<String>(),"project":project}),
                ));
                if results.len() > 10000 {
                    results.sort_by(|a, b| b.0.total_cmp(&a.0));
                    results.truncate(5000);
                }
            }
        }
    }
    results.sort_by(|a, b| b.0.total_cmp(&a.0));
    // Pair at most one transcript row with one saved copy of the same prompt.
    // Compare the full text before truncating it for MCP. Repeated submissions stay distinct.
    let mut copies: HashMap<(u64, bool), Vec<f64>> = HashMap::new();
    results
        .into_iter()
        .filter_map(|(when, saved, key, row)| {
            if let Some(matches) = copies.get_mut(&(key, !saved)) {
                if matches.last().is_some_and(|at| at - when <= 30.0) {
                    matches.pop();
                    return None;
                }
            }
            copies.entry((key, saved)).or_default().push(when);
            Some(row)
        })
        .take(5000)
        .collect()
}

/// Which agents' new prompts hooks save. Off until turned on. Reading prompts via MCP requires its own explicit permission.
pub struct Capture(BTreeMap<String, bool>);

impl Capture {
    pub fn load() -> Self {
        Self::read(&usage::data_dir()).unwrap_or_else(|_| Self(BTreeMap::new()))
    }

    pub fn enabled(&self, agent: HookAgent) -> bool {
        self.0.get(agent.name()).copied().unwrap_or(false)
    }

    fn read(dir: &Path) -> std::io::Result<Self> {
        let path = dir.join("prompt-settings.json");
        match path.symlink_metadata() {
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Self(BTreeMap::new())),
            Ok(meta) if meta.is_file() && meta.len() <= 16384 => Ok(Self(serde_json::from_slice(&fs::read(path)?)?)),
            _ => Err(std::io::ErrorKind::InvalidData.into()),
        }
    }

    pub fn toggle(agent: HookAgent) -> std::io::Result<()> {
        Self::toggle_in(&usage::data_dir(), agent)
    }

    fn toggle_in(dir: &Path, agent: HookAgent) -> std::io::Result<()> {
        let mut prefs = Self::read(dir)?;
        prefs.0.insert(agent.name().to_owned(), !prefs.enabled(agent));
        fs::create_dir_all(dir)?;
        let temp = dir.join(format!("prompt-settings.{}.tmp", crate::new_id()));
        let mut options = fs::OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        let mut handle = options.open(&temp)?;
        let result = std::io::Write::write_all(&mut handle, &serde_json::to_vec(&prefs.0)?);
        drop(handle);
        let result = result.and_then(|_| fs::rename(&temp, dir.join("prompt-settings.json")));
        if result.is_err() {
            let _ = fs::remove_file(temp);
        }
        result
    }
}

pub(crate) fn save(agent: HookAgent, text: &str, project: Option<String>) {
    let text = text.trim();
    if text.is_empty()
        || ["<", "# AGENTS.md", "[Request interrupted", "Caveat:"]
            .iter()
            .any(|p| text.starts_with(p))
        || !Capture::load().enabled(agent)
    {
        return;
    }
    let dir = usage::data_dir();
    if fs::create_dir_all(&dir).is_err() {
        return;
    }
    let file = dir.join("prompts.jsonl");
    if file.symlink_metadata().is_ok_and(|m| !m.is_file()) {
        return;
    }
    let mut options = fs::OpenOptions::new();
    options.create(true).append(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600).custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK);
    }
    let Ok(mut handle) = options.open(file) else { return };
    #[cfg(unix)]
    {
        use std::os::unix::fs::{MetadataExt, PermissionsExt};
        if !handle
            .metadata()
            .is_ok_and(|m| m.nlink() == 1 && m.is_file() && m.uid() == unsafe { libc::geteuid() })
            || handle.set_permissions(fs::Permissions::from_mode(0o600)).is_err()
        {
            return;
        }
    }
    let line =
        json!({"agent":agent.name(),"date":format_date(now()),"text":text.chars().take(20000).collect::<String>(),"project":project});
    let _ = std::io::Write::write_all(&mut handle, format!("{line}\n").as_bytes());
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn changing_one_agent_preserves_other_choices_and_malformed_files() {
        let dir = std::env::temp_dir().join(crate::new_id());
        let path = dir.join("prompt-settings.json");
        assert!(!HookAgent::ALL.iter().any(|a| Capture::read(&dir).unwrap().enabled(*a)));
        Capture::toggle_in(&dir, HookAgent::Codex).unwrap();
        assert!(Capture::read(&dir).unwrap().enabled(HookAgent::Codex));
        assert!(!Capture::read(&dir).unwrap().enabled(HookAgent::Claude));
        Capture::toggle_in(&dir, HookAgent::Claude).unwrap();
        Capture::toggle_in(&dir, HookAgent::Codex).unwrap();
        let prefs = Capture::read(&dir).unwrap();
        assert!(prefs.enabled(HookAgent::Claude));
        assert!(!prefs.enabled(HookAgent::Codex));
        fs::write(&path, b"{").unwrap();
        assert!(Capture::toggle_in(&dir, HookAgent::Grok).is_err());
        assert_eq!(fs::read(path).unwrap(), b"{");
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn the_dashboard_gets_a_bounded_newest_first_list() {
        let rows = || (0..5).map(|i| json!({"text":format!("prompt {i}")})).collect::<Vec<_>>();
        let all = bounded(rows(), 10, 1000);
        assert_eq!((all["rows"].as_array().unwrap().len(), &all["more"]), (5, &json!(false)));
        let few = bounded(rows(), 3, 1000);
        assert_eq!((few["rows"].as_array().unwrap().len(), &few["more"]), (3, &json!(true)));
        let small = bounded(rows(), 10, 17);
        assert_eq!(
            (small["rows"][1]["text"].as_str(), small["rows"].as_array().unwrap().len()),
            (Some("prompt 1"), 2)
        );
    }

    #[test]
    fn clearing_removes_only_saved_prompts() {
        let dir = std::env::temp_dir().join(crate::new_id());
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("prompts.jsonl"), b"{}").unwrap();
        fs::write(dir.join("prompt-settings.json"), b"{}").unwrap();
        clear_in(&dir).unwrap();
        clear_in(&dir).unwrap(); // Nothing saved is fine.
        assert!(!dir.join("prompts.jsonl").exists() && dir.join("prompt-settings.json").exists());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn prompts_with_attachments_keep_their_text_and_tool_replies_are_skipped() {
        let read = |content: Value| extract("claude", &json!({"type":"user","message":{"content":content}}), &mut String::new());
        let image = json!({"type":"image","source":{}});
        assert_eq!(
            read(json!([image, {"type":"text","text":"what is this"}])).as_deref(),
            Some("what is this")
        );
        assert_eq!(
            read(json!([{"type":"tool_result","content":"ok"},{"type":"text","text":"note"}])),
            None
        );
    }
}
