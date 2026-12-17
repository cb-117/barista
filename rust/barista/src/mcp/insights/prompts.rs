use super::*;
use crate::hooks::HookAgent;
use std::{collections::HashMap, hash::BuildHasher};
use std::{
    fs,
    io::{BufRead, BufReader},
    path::{Path, PathBuf},
};

fn logs(path: &Path, files: &mut Vec<PathBuf>, depth: usize) {
    if depth > 10 {
        return;
    }
    for e in fs::read_dir(path).into_iter().flatten().flatten() {
        let Ok(t) = e.file_type() else { continue };
        if t.is_file() && e.path().extension().is_some_and(|s| s == "jsonl") {
            files.push(e.path());
        } else if t.is_dir() && e.file_name() != "subagents" {
            logs(&e.path(), files, depth + 1)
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
            rows(content)
                .iter()
                .map(|part| if part["type"] == "text" { part["text"].as_str() } else { None })
                .collect::<Option<Vec<_>>>()
                .map(|parts| parts.join("\n"))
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
    let since = now() - args["days"].as_f64().unwrap_or(7.0) * 86400.0;
    let search = args["search"].as_str().unwrap_or_default().to_lowercase();
    let policy = Capture::load();
    let mut results = vec![];
    let hash = std::collections::hash_map::RandomState::new();
    for (agent, root) in [("saved", ""), ("claude", ".claude/projects"), ("codex", ".codex/sessions")] {
        if agent != "saved" && !HookAgent::parse(agent).is_some_and(|a| policy.enabled(a)) {
            continue;
        }
        let mut paths = vec![];
        if agent == "saved" {
            paths.push(usage::data_dir().join("prompts.jsonl"));
        } else {
            let (key, subdir) = if agent == "claude" {
                ("CLAUDE_CONFIG_DIR", "projects")
            } else {
                ("CODEX_HOME", "sessions")
            };
            if let Some(dir) = std::env::var_os(key).filter(|d| !d.is_empty()) {
                logs(&PathBuf::from(dir).join(subdir), &mut paths, 0);
            } else if let Some(home) = dirs::home_dir() {
                logs(&home.join(root), &mut paths, 0);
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
                    json!({"agent":author,"date":format_date(at),"text":text.chars().take(2000).collect::<String>(),"project":project}),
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

/// Hook capture is local. Reading prompts via MCP requires its own explicit permission.
pub struct Capture(BTreeMap<String, bool>);

impl Capture {
    pub fn load() -> Self {
        Self::read(&usage::data_dir()).unwrap_or_else(|_| Self::disabled())
    }

    pub fn enabled(&self, agent: HookAgent) -> bool {
        self.0.get(agent.name()).copied().unwrap_or(true)
    }

    fn disabled() -> Self {
        Self(HookAgent::ALL.into_iter().map(|a| (a.name().to_owned(), false)).collect())
    }

    fn read(dir: &Path) -> std::io::Result<Self> {
        let read = |file: &str| -> std::io::Result<Option<Vec<u8>>> {
            let path = dir.join(file);
            match path.symlink_metadata() {
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
                Ok(meta) if meta.is_file() && meta.len() <= 16384 => fs::read(path).map(Some),
                _ => Err(std::io::ErrorKind::InvalidData.into()),
            }
        };
        if let Some(data) = read("prompt-settings.json")? {
            return Ok(Self(serde_json::from_slice(&data)?));
        }
        match read("save-prompts")?.as_deref() {
            Some(b"0") => Ok(Self::disabled()),
            Some(b"1") | None => Ok(Self(BTreeMap::new())),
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
        assert!(HookAgent::ALL.iter().all(|a| Capture::read(&dir).unwrap().enabled(*a)));
        Capture::toggle_in(&dir, HookAgent::Codex).unwrap();
        assert!(!Capture::read(&dir).unwrap().enabled(HookAgent::Codex));
        assert!(Capture::read(&dir).unwrap().enabled(HookAgent::Claude));
        fs::remove_file(&path).unwrap();
        fs::write(dir.join("save-prompts"), b"0").unwrap();
        Capture::toggle_in(&dir, HookAgent::Claude).unwrap();
        let prefs = Capture::read(&dir).unwrap();
        assert!(prefs.enabled(HookAgent::Claude));
        assert!(!prefs.enabled(HookAgent::Codex));
        fs::write(&path, b"{").unwrap();
        assert!(Capture::toggle_in(&dir, HookAgent::Grok).is_err());
        assert_eq!(fs::read(path).unwrap(), b"{");
        fs::remove_dir_all(dir).unwrap();
    }
}
