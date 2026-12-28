//! User-initiated stdio registration. Never execute commands found in client settings.
use crate::hooks::{resolve_symlinks, HookAgent};
use crate::{CoffeeError, Result};
use serde_json::{json, Value};
use std::{
    fs,
    io::Write,
    path::{Path, PathBuf},
};

fn location(agent: HookAgent) -> Option<PathBuf> {
    let home = dirs::home_dir()?;
    let base = |key: &str, fallback: &str| {
        std::env::var_os(key)
            .filter(|s| !s.is_empty())
            .map(PathBuf::from)
            .unwrap_or_else(|| home.join(fallback))
    };
    Some(match agent {
        HookAgent::Claude => home.join(".claude.json"),
        HookAgent::Codex => base("CODEX_HOME", ".codex").join("config.toml"),
        HookAgent::Cursor => home.join(".cursor/mcp.json"),
        HookAgent::Copilot => base("COPILOT_HOME", ".copilot").join("mcp-config.json"),
        HookAgent::Grok => return None,
    })
}

fn conflict() -> CoffeeError {
    CoffeeError::msg("Cannot safely edit this MCP configuration. Review the barista entry manually.")
}

pub fn status(agent: HookAgent, cli_path: &str) -> &'static str {
    let Some(path) = location(agent) else { return "unsupported" };
    let original = match fs::read_to_string(path) {
        Ok(s) => s,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return "missing",
        Err(_) => return "stale",
    };
    match configured(agent, &original) {
        Ok(Some(path)) if path == cli_path => "connected",
        Ok(None) => "missing",
        _ => "stale",
    }
}

pub fn install(agent: HookAgent, cli_path: &str) -> Result<()> {
    update(agent, Some(cli_path))
}
pub fn uninstall(agent: HookAgent, _cli_path: &str) -> Result<()> {
    update(agent, None)
}

fn write_new(path: &Path, data: &[u8]) -> Result<()> {
    let mut options = fs::OpenOptions::new();
    options.create_new(true).write(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(path)?;
    file.write_all(data)?;
    file.sync_all()?;
    Ok(())
}

fn update(agent: HookAgent, cli: Option<&str>) -> Result<()> {
    let path = resolve_symlinks(&location(agent).ok_or_else(conflict)?);
    let read = || match fs::read_to_string(&path) {
        Ok(text) => Ok(Some(text)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e),
    };
    let original = read()?;
    let current = original.as_deref().unwrap_or_default();
    let next = edit(agent, current, cli)?;
    if next == current {
        return Ok(());
    }
    let folder = path.parent().ok_or_else(conflict)?;
    fs::create_dir_all(folder)?;
    if original.is_some() {
        let mut backup = path.as_os_str().to_owned();
        backup.push(chrono::Local::now().format(".bak-%Y-%m-%dT%H%M%S%.9f").to_string());
        write_new(Path::new(&backup), current.as_bytes())?;
    }
    let temp = folder.join(format!(".barista-{}.tmp", crate::new_id()));
    write_new(&temp, next.as_bytes())?;
    let result = (|| {
        if read()? != original {
            return Err(conflict());
        }
        fs::rename(&temp, &path)?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(temp);
    }
    result
}

fn root(original: &str) -> Result<Value> {
    if original.trim().is_empty() {
        return Ok(json!({}));
    }
    let root: Value = serde_json::from_str(original).map_err(|_| conflict())?;
    if !root.is_object() || root.get("mcpServers").is_some_and(|v| !v.is_object()) {
        return Err(conflict());
    }
    Ok(root)
}

fn managed_path(command: &str) -> bool {
    matches!(command.rsplit(['/', '\\']).next(), Some("barista" | "barista.exe"))
}

fn entry(agent: HookAgent, cli: &str) -> Value {
    let mut item = json!({"command":cli,"args":["mcp"]});
    match agent {
        HookAgent::Claude => item["type"] = json!("stdio"),
        HookAgent::Copilot => {
            item["type"] = json!("local");
            item["tools"] = json!(["*"]);
        }
        _ => {}
    }
    item
}

fn configured(agent: HookAgent, original: &str) -> Result<Option<String>> {
    match agent {
        HookAgent::Grok => Err(conflict()),
        HookAgent::Codex => Ok(toml_entry(original)?.map(|(cli, _)| cli)),
        _ => {
            let config = root(original)?;
            let Some(item) = config["mcpServers"].get("barista") else {
                return Ok(None);
            };
            let cli = item["command"].as_str().ok_or_else(conflict)?;
            let mut item = item.clone();
            // "Copy MCP setup" leaves out the type, which Claude Code takes as stdio.
            if agent == HookAgent::Claude && item["type"].is_null() {
                item["type"] = json!("stdio");
            }
            if !managed_path(cli) || item != entry(agent, cli) {
                return Err(conflict());
            }
            Ok(Some(cli.to_owned()))
        }
    }
}

fn edit(agent: HookAgent, original: &str, cli: Option<&str>) -> Result<String> {
    if configured(agent, original)?.as_deref() == cli {
        return Ok(original.to_owned());
    }
    if agent == HookAgent::Codex {
        let mut text = original.to_owned();
        if let Some((_, range)) = toml_entry(original)? {
            text.replace_range(range, "");
        }
        if let Some(cli) = cli {
            if !text.is_empty() && !text.ends_with('\n') {
                text.push('\n');
            }
            text.push_str(&format!("[mcp_servers.barista]\ncommand = {}\nargs = [\"mcp\"]\n", json!(cli)));
        }
        return Ok(text);
    }
    let mut config = root(original)?;
    if let Some(cli) = cli {
        config["mcpServers"]["barista"] = entry(agent, cli);
    } else {
        config["mcpServers"].as_object_mut().ok_or_else(conflict)?.remove("barista");
    }
    Ok(serde_json::to_string_pretty(&config).map_err(|_| conflict())? + "\n")
}

/// Only edit the exact, single stdio table written by Barista. Decline multiline strings,
/// quoted/dotted aliases, extra keys or nested tables rather than corrupt a custom config.
fn toml_entry(text: &str) -> Result<Option<(String, std::ops::Range<usize>)>> {
    let mut found = None;
    let mut offset = 0;
    let mut lines = text.split_inclusive('\n');
    while let Some(line) = lines.next() {
        let start = offset;
        offset += line.len();
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if trimmed.contains("\"\"\"") || trimmed.contains("'''") {
            return Err(conflict());
        }
        if trimmed == "[mcp_servers.barista]" {
            if found.is_some() {
                return Err(conflict());
            }
            let command = lines.next().ok_or_else(conflict)?;
            let args = lines.next().ok_or_else(conflict)?;
            let cli: String =
                serde_json::from_str(command.trim().strip_prefix("command = ").ok_or_else(conflict)?).map_err(|_| conflict())?;
            if !managed_path(&cli) || args.trim() != "args = [\"mcp\"]" {
                return Err(conflict());
            }
            offset += command.len() + args.len();
            found = Some((cli, start..offset));
            continue;
        }
        let canonical = trimmed.split('#').next().unwrap_or_default().replace([' ', '\t', '"', '\''], "");
        if canonical.contains("mcp_servers.barista")
            || canonical.starts_with("mcp_servers=")
            || canonical.starts_with("barista=")
            || canonical.starts_with("barista.")
        {
            return Err(conflict());
        }
        if found.is_some() && !trimmed.starts_with('[') {
            return Err(conflict());
        }
        if trimmed.starts_with('[') {
            if !canonical.ends_with(']') {
                return Err(conflict());
            }
            if let Some((_, range)) = &found {
                if range.end <= start {
                    // Scan later sections too for duplicate or nested entries.
                    for later in text[start..].lines() {
                        let key = later.split('#').next().unwrap_or_default().replace([' ', '\t', '"', '\''], "");
                        if key.contains("mcp_servers.barista") || key.starts_with("barista=") || key.starts_with("barista.") {
                            return Err(conflict());
                        }
                    }
                    break;
                }
            }
        }
    }
    Ok(found)
}

#[cfg(test)]
mod tests {
    use super::*;
    const CLI: &str = "/Applications/Barista.app/Contents/Helpers/barista";

    #[test]
    fn json_preserves_unrelated_servers_and_settings() {
        let source = r#"{"theme":"dark","mcpServers":{"other":{"command":"x"}}}"#;
        for agent in [HookAgent::Claude, HookAgent::Copilot, HookAgent::Cursor] {
            let output = edit(agent, source, Some(CLI)).unwrap();
            let config: Value = serde_json::from_str(&output).unwrap();
            assert_eq!(config["mcpServers"]["barista"]["args"], json!(["mcp"]));
            assert_eq!(config["mcpServers"]["barista"]["command"], CLI);
            assert_eq!(edit(agent, &output, Some(CLI)).unwrap(), output);
            let clean = edit(agent, &output, None).unwrap();
            assert_eq!(
                serde_json::from_str::<Value>(&clean).unwrap(),
                serde_json::from_str::<Value>(source).unwrap()
            );
        }
    }

    #[test]
    fn pasted_claude_setup_is_recognized() {
        let pasted = json!({"mcpServers":{"barista":{"command":CLI,"args":["mcp"]}}}).to_string();
        assert_eq!(configured(HookAgent::Claude, &pasted).unwrap().as_deref(), Some(CLI));
        assert!(edit(HookAgent::Claude, &pasted, Some("/New/barista"))
            .unwrap()
            .contains("/New/barista"));
        assert!(configured(HookAgent::Copilot, &pasted).is_err());
    }

    #[test]
    fn toml_preserves_neighboring_tables_and_escaped_paths() {
        let source = "[mcp_servers.other]\ncommand = \"other\"\n";
        let cli = r#"C:\Barista Test\barista.exe"#;
        let output = edit(HookAgent::Codex, source, Some(cli)).unwrap();
        assert!(output.contains(r#"command = "C:\\Barista Test\\barista.exe""#));
        assert_eq!(edit(HookAgent::Codex, &output, Some(cli)).unwrap(), output);
        let later = "[features]\nfoo = true\n";
        let clean = edit(HookAgent::Codex, &(output + later), None).unwrap();
        assert!(clean.starts_with(source) && clean.ends_with(later) && !clean.contains("barista"));
    }

    #[test]
    fn refuses_malformed_or_unmanaged_entries() {
        for invalid in ["{", r#"{"mcpServers":5}"#, r#"{"mcpServers":{"barista":{"command":"my-service"}}}"#] {
            assert!(edit(HookAgent::Claude, invalid, Some(CLI)).is_err());
        }
        for invalid in [
            "[mcp_servers.barista]\nurl='https://example.org'",
            "[mcp_servers.barista.env]\nkey = true",
            "[mcp_servers.\"barista\"]\nargs = []",
            "[mcp_servers]\nbarista.command = \"mine\"",
        ] {
            assert!(edit(HookAgent::Codex, invalid, Some(CLI)).is_err());
        }
        assert!(edit(HookAgent::Grok, "", Some(CLI)).is_err());
    }
}
