import Foundation

/// Registers Barista's stdio MCP server (`barista mcp`) in each agent's own MCP configuration, and
/// reports whether it is there and points at this copy. Only the entry named "barista" is touched.
public enum MCPConfig {
    public enum Status: String, Sendable { case connected, stale, missing, unsupported }

    public static let name = "barista"

    /// Where each agent keeps user-level MCP servers; nil where Barista doesn't manage it.
    public static func url(for agent: HookAgent, home: URL? = nil) -> URL? {
        let root = home ?? FileManager.default.homeDirectoryForCurrentUser
        switch agent {
        case .claude: return root.appendingPathComponent(".claude.json")
        case .codex: return (home?.appendingPathComponent(".codex") ?? ProcessInfo.processInfo.environment["CODEX_HOME"].map(URL.init(fileURLWithPath:)) ?? root.appendingPathComponent(".codex")).appendingPathComponent("config.toml")
        case .cursor: return root.appendingPathComponent(".cursor/mcp.json")
        case .copilot: return (home?.appendingPathComponent(".copilot") ?? ProcessInfo.processInfo.environment["COPILOT_HOME"].map(URL.init(fileURLWithPath:)) ?? root.appendingPathComponent(".copilot")).appendingPathComponent("mcp-config.json")
        case .grok: return nil
        }
    }

    public static func status(_ agent: HookAgent, cliPath: String, home: URL? = nil) -> Status {
        guard let url = url(for: agent, home: home) else { return .unsupported }
        guard let command = installedCommand(agent, url: url) else { return .missing }
        return command == cliPath ? .connected : .stale
    }

    public static func install(_ agent: HookAgent, cliPath: String, home: URL? = nil) throws {
        guard let url = url(for: agent, home: home) else { throw CoffeeError.message("\(agent.displayName) MCP setup isn’t supported yet.") }
        if agent == .codex { return try editTOML(url) { removeBlock($0) + block(cliPath) } }
        try editJSON(url) { root in
            var root = root
            var servers = root["mcpServers"] as? [String: Any] ?? [:]
            var entry: [String: Any] = ["command": cliPath, "args": ["mcp"]]
            if agent == .claude { entry["type"] = "stdio" }
            if agent == .copilot { entry["type"] = "local"; entry["tools"] = ["*"] }
            servers[name] = entry
            root["mcpServers"] = servers
            return root
        }
    }

    public static func uninstall(_ agent: HookAgent, home: URL? = nil) throws {
        guard let url = url(for: agent, home: home), FileManager.default.fileExists(atPath: url.path) else { return }
        if agent == .codex { return try editTOML(url) { removeBlock($0) } }
        try editJSON(url) { root in
            var root = root
            var servers = root["mcpServers"] as? [String: Any] ?? [:]
            servers.removeValue(forKey: name)
            root["mcpServers"] = servers
            return root
        }
    }

    // MARK: Reading

    static func installedCommand(_ agent: HookAgent, url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if agent == .codex {
            let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
            guard let range = text.range(of: "[mcp_servers.\(name)]") else { return nil }
            let after = text[range.upperBound...]
            let section = after.range(of: "\n[").map { after[..<$0.lowerBound] } ?? after
            guard section.split(separator: "\n").contains(where: { $0.filter { !$0.isWhitespace } == "args=[\"mcp\"]" }) else { return "" }
            for line in section.split(separator: "\n") where line.trimmingCharacters(in: .whitespaces).hasPrefix("command") {
                if let first = line.firstIndex(of: "\""), let last = line.lastIndex(of: "\""), first < last {
                    return String(line[line.index(after: first)..<last]).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
                }
            }
            return nil
        }
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let entry = (root?["mcpServers"] as? [String: Any])?[name] as? [String: Any] else { return nil }
        guard entry["args"] as? [String] == ["mcp"] else { return "" }
        return entry["command"] as? String
    }

    // MARK: Writing

    private static func editJSON(_ url: URL, _ change: ([String: Any]) -> [String: Any]) throws {
        let url = url.resolvingSymlinksInPath()
        var root: [String: Any] = [:]
        let original = FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        if let data = original, !data.isEmpty {
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw CoffeeError.message("\(url.path) isn’t valid JSON, so Barista left it unchanged.")
            }
            guard parsed["mcpServers"] == nil || parsed["mcpServers"] is [String: Any] else {
                throw CoffeeError.message("Invalid MCP server list. No changes made.")
            }
            root = parsed
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: change(root), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try ConfigurationBackup.replace(url, original: original, data: data)
    }

    private static func editTOML(_ url: URL, _ change: (String) -> String) throws {
        let url = url.resolvingSymlinksInPath()
        let original = FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        guard let text = String(data: original ?? Data(), encoding: .utf8),
              !text.contains("\"\"\""), !text.contains(String(repeating: "'", count: 3)),
              text.components(separatedBy: "[mcp_servers.barista]").count <= 2 else {
            throw CoffeeError.message("Cannot safely edit this TOML file. No changes made.")
        }
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && (!trimmed.contains("]") ||
                (trimmed.contains("barista") && trimmed != "[mcp_servers.barista]" && !trimmed.hasPrefix("[mcp_servers.barista."))) {
                throw CoffeeError.message("Ambiguous TOML section. No changes made.")
            }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let windows = text.contains("\r\n")
        let updated = change(text.replacingOccurrences(of: "\r\n", with: "\n"))
        let result = windows ? updated.replacingOccurrences(of: "\n", with: "\r\n") : updated
        try ConfigurationBackup.replace(url, original: original, data: Data(result.utf8))
    }

    static func block(_ cliPath: String) -> String {
        let quoted = cliPath.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\n[mcp_servers.\(name)]\ncommand = \"\(quoted)\"\nargs = [\"mcp\"]\n"
    }

    /// Removes the [mcp_servers.barista] table (and its sub-tables) and nothing else.
    static func removeBlock(_ text: String) -> String {
        var kept: [Substring] = []
        var inside = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                inside = trimmed == "[mcp_servers.\(name)]" || trimmed.hasPrefix("[mcp_servers.\(name).")
            }
            if !inside { kept.append(line) }
        }
        var result = kept.joined(separator: "\n")
        while result.hasSuffix("\n\n") { result.removeLast() }
        return result
    }
}

enum ConfigurationBackup {
    static func save(_ url: URL) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HHmmss"
        let first = url.appendingPathExtension("bak-" + formatter.string(from: Date()))
        let backup = FileManager.default.fileExists(atPath: first.path) ? first.appendingPathExtension(UUID().uuidString) : first
        try FileManager.default.copyItem(at: url, to: backup)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
    }

    static func replace(_ url: URL, original: Data?, data: Data) throws {
        if data == original { return }
        if original != nil { try save(url) }
        let current = FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        guard original == current else { throw CoffeeError.message("Settings changed during the edit. Please retry.") }
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".barista-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(temporary.path, url.path) == 0 else { throw CoffeeError.message("Could not update settings.") }
    }
}
