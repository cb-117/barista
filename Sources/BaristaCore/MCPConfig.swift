import Foundation

/// Registers Barista's stdio MCP server (`barista mcp`) in each agent's own MCP configuration, and
/// reports whether it is there and points at this copy. Only the entry named "barista" is touched.
public enum MCPConfig {
    public enum Status: String, Sendable { case connected, stale, missing, unsupported }

    public static let name = "barista"

    /// Where each agent keeps user-level MCP servers; nil where Barista doesn't manage it.
    public static func url(for agent: HookAgent, home: URL? = nil) -> URL? {
        let root = home ?? FileManager.default.homeDirectoryForCurrentUser
        func folder(_ key: String, _ fallback: String) -> URL {
            // A test home wins over the environment, and an empty variable counts as unset.
            let set = home == nil ? ProcessInfo.processInfo.environment[key].flatMap { $0.isEmpty ? nil : $0 } : nil
            return set.map(URL.init(fileURLWithPath:)) ?? root.appendingPathComponent(fallback)
        }
        switch agent {
        case .claude: return root.appendingPathComponent(".claude.json")
        case .codex: return folder("CODEX_HOME", ".codex").appendingPathComponent("config.toml")
        case .cursor: return root.appendingPathComponent(".cursor/mcp.json")
        case .copilot: return folder("COPILOT_HOME", ".copilot").appendingPathComponent("mcp-config.json")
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
        if agent == .codex { return try editTOML(url, cliPath: cliPath) }
        try editJSON(url) { root in
            var root = root
            var servers = root["mcpServers"] as? [String: Any] ?? [:]
            try requireManaged(servers[name], agent: agent)
            servers[name] = entry(for: agent, cliPath: cliPath)
            root["mcpServers"] = servers
            return root
        }
    }

    public static func uninstall(_ agent: HookAgent, home: URL? = nil) throws {
        guard let url = url(for: agent, home: home), FileManager.default.fileExists(atPath: url.path) else { return }
        if agent == .codex { return try editTOML(url, cliPath: nil) }
        try editJSON(url) { root in
            var root = root
            var servers = root["mcpServers"] as? [String: Any] ?? [:]
            try requireManaged(servers[name], agent: agent)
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

    private static func editJSON(_ url: URL, _ change: ([String: Any]) throws -> [String: Any]) throws {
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
        let changed = try change(root)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: changed, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try ConfigurationBackup.replace(url, original: original, data: data)
    }

    private static let conflict = CoffeeError.message("There’s already a custom “barista” MCP server in this file, so Barista left it unchanged. Review it by hand.")

    /// Barista's own command, in any folder: a moved copy can be repaired, someone else's server can't be replaced.
    private static func isManaged(_ command: String) -> Bool {
        ["barista", "barista.exe"].contains(command.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? "")
    }

    /// Passes when there is no entry, or when it is exactly what Barista writes.
    private static func requireManaged(_ existing: Any?, agent: HookAgent) throws {
        guard let existing else { return }
        guard let existing = existing as? [String: Any], let command = existing["command"] as? String, isManaged(command),
              NSDictionary(dictionary: existing).isEqual(to: entry(for: agent, cliPath: command)) else { throw conflict }
    }

    private static func entry(for agent: HookAgent, cliPath: String) -> [String: Any] {
        var entry: [String: Any] = ["command": cliPath, "args": ["mcp"]]
        if agent == .claude { entry["type"] = "stdio" }
        if agent == .copilot { entry["type"] = "local"; entry["tools"] = ["*"] }
        return entry
    }

    private static func editTOML(_ url: URL, cliPath: String?) throws {
        let url = url.resolvingSymlinksInPath()
        let original = FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        guard let text = String(data: original ?? Data(), encoding: .utf8) else {
            throw CoffeeError.message("\(url.path) isn’t valid text, so Barista left it unchanged.")
        }
        let windows = text.contains("\r\n")
        let updated = try editedTOML(text.replacingOccurrences(of: "\r\n", with: "\n"), cliPath: cliPath)
        let result = windows ? updated.replacingOccurrences(of: "\n", with: "\r\n") : updated
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ConfigurationBackup.replace(url, original: original, data: Data(result.utf8))
    }

    static func editedTOML(_ text: String, cliPath: String?) throws -> String {
        var lines = text.components(separatedBy: "\n")
        let entry = try tomlEntry(lines)
        if entry?.command == cliPath { return text }
        if let entry { lines.removeSubrange(entry.lines) }
        var result = lines.joined(separator: "\n")
        while result.hasSuffix("\n\n") { result.removeLast() }
        guard let cliPath else { return result }
        if !result.isEmpty, !result.hasSuffix("\n") { result += "\n" }
        return result + block(cliPath)
    }

    static func block(_ cliPath: String) -> String {
        let quoted = cliPath.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\n[mcp_servers.\(name)]\ncommand = \"\(quoted)\"\nargs = [\"mcp\"]\n"
    }

    /// Finds the one table Barista writes. Anything else that could define the same server (inline, dotted,
    /// or quoted keys, sub-tables, extra settings) or that this can't read safely (multi-line strings) is
    /// refused rather than edited. Matches toml_entry in rust/barista/src/mcp/config.rs.
    private static func tomlEntry(_ lines: [String]) throws -> (command: String, lines: Range<Int>)? {
        var found: (command: String, lines: Range<Int>)?
        var inside = false
        var i = 0
        while i < lines.count {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            defer { i += 1 }
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.contains("\"\"\"") || line.contains("\u{27}\u{27}\u{27}") { throw conflict }
            if line == "[mcp_servers.\(name)]" {
                guard found == nil, i + 2 < lines.count, lines[i + 1].hasPrefix("command = "),
                      let command = try? JSONSerialization.jsonObject(with: Data(lines[i + 1].dropFirst(10).utf8), options: .fragmentsAllowed) as? String,
                      isManaged(command), lines[i + 2].trimmingCharacters(in: .whitespaces) == "args = [\"mcp\"]" else { throw conflict }
                found = (command, i..<(i + 3))
                inside = true
                i += 2
                continue
            }
            let key = line.prefix { $0 != "#" }.filter { !" \t\"'".contains($0) }
            if key.contains("mcp_servers.\(name)") || ["mcp_servers=", "\(name)=", "\(name)."].contains(where: key.hasPrefix) { throw conflict }
            if line.hasPrefix("[") { inside = false } else if inside { throw conflict }
        }
        return found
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
