import Foundation

/// The prompts you typed into Claude Code and Codex, read from their own logs on this Mac.
/// Read-only and on demand: Barista doesn't copy, store, or send them anywhere.
public struct Prompt: Identifiable, Sendable, Equatable {
    public let id: String
    /// The HookAgent raw value: claude, codex, cursor, copilot, or grok.
    public let agent: String
    public var agentName: String { HookAgent(rawValue: agent)?.displayName ?? agent }
    public let text: String
    public let date: Date
    /// The folder the agent was working in, by name.
    public let project: String?
}

public enum PromptLog {
    /// The newest prompts from the last `days` days, newest first.
    public static func recent(days: Int = 30, limit: Int = 500, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                              savedFolder: URL? = nil, now: Date = Date()) -> [Prompt] {
        let since = now.addingTimeInterval(-Double(days) * 86400)
        var prompts: [Prompt] = []
        for file in files(in: home.appendingPathComponent(".claude/projects"), since: since) {
            prompts += claude(file, since: since)
        }
        for file in files(in: home.appendingPathComponent(".codex/sessions"), since: since) {
            prompts += codex(file, since: since)
        }
        prompts += saved(since: since, folder: savedFolder ?? UsageLocations.dataDirectory)
        return Array(prompts.sorted { $0.date > $1.date }.prefix(limit))
    }

    // MARK: Saved prompts (Cursor, GitHub Copilot, Grok Build)

    /// Whether hooks save prompts for agents whose logs Barista can't read. Off unless you turn it on.
    public static var savesPrompts: Bool {
        get { UserDefaults(suiteName: "com.connorbescos.barista")?.bool(forKey: "savePrompts") ?? false }
        set { UserDefaults(suiteName: "com.connorbescos.barista")?.set(newValue, forKey: "savePrompts") }
    }
    static func savedURL(_ folder: URL) -> URL { folder.appendingPathComponent("prompts.jsonl") }

    /// Appends one prompt from a hook to Barista's own file on this Mac (owner-only permissions).
    public static func save(agent: HookAgent, text: String, project: String?, folder: URL = UsageLocations.dataDirectory, now: Date = Date()) {
        guard let text = clean(text) else { return }
        let record: [String: Any] = ["agent": agent.rawValue, "date": ISO8601DateFormatter().string(from: now),
                                     "text": String(text.prefix(20_000)), "project": project ?? NSNull()]
        guard var line = try? JSONSerialization.data(withJSONObject: record) else { return }
        line.append(10)
        let url = savedURL(folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    }

    static func saved(since: Date, folder: URL) -> [Prompt] {
        lines(savedURL(folder), markers: [#""agent""#]).enumerated().compactMap { index, record in
            guard let agent = record["agent"] as? String, let text = record["text"] as? String,
                  let when = date(record["date"]), when >= since else { return nil }
            return Prompt(id: "saved-\(index)", agent: agent, text: text, date: when, project: record["project"] as? String)
        }
    }

    /// Deletes every saved prompt (the agents' own logs are untouched).
    public static func clearSaved(folder: URL = UsageLocations.dataDirectory) {
        try? FileManager.default.removeItem(at: savedURL(folder))
    }

    /// .jsonl files under `root` changed since `since`.
    static func files(in root: URL, since: Date) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey],
                                                          options: [.skipsHiddenFiles]) else { return [] }
        var found: [URL] = []
        for case let url as URL in walker where url.pathExtension == "jsonl" {
            // Subagent transcripts carry the parent's prompts, not yours.
            if url.path.contains("/subagents/") { continue }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if modified >= since { found.append(url) }
        }
        return found
    }

    // ISO8601DateFormatter is safe to share once configured.
    nonisolated(unsafe) private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return iso.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
    /// Parses only lines that contain one of `markers` and none of `skip`, found with memmem across the
    /// whole file rather than splitting it: agent logs are large and mostly tool output.
    private static func lines(_ url: URL, markers: [String], skip: [String] = []) -> [[String: Any]] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { return [] }
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [[String: Any]] in
            guard let base = raw.baseAddress else { return [] }
            let count = raw.count
            var records: [(Int, [String: Any])] = []
            var seen = Set<Int>()
            func contains(_ needle: [UInt8], _ start: Int, _ end: Int) -> Bool {
                needle.withUnsafeBytes { memmem(base + start, end - start, $0.baseAddress, needle.count) != nil }
            }
            let skips = skip.map { Array($0.utf8) }
            for marker in markers.map({ Array($0.utf8) }) {
                var from = 0
                while from < count {
                    guard let hit = marker.withUnsafeBytes({ memmem(base + from, count - from, $0.baseAddress, marker.count) }) else { break }
                    let offset = base.distance(to: UnsafeRawPointer(hit))
                    var start = offset
                    while start > 0, raw[start - 1] != 10 { start -= 1 }
                    let rest = memchr(base + offset, 10, count - offset)
                    let end = rest.map { base.distance(to: UnsafeRawPointer($0)) } ?? count
                    from = end + 1
                    guard seen.insert(start).inserted, !skips.contains(where: { contains($0, start, end) }) else { continue }
                    let line = Data(bytes: base + start, count: end - start)
                    if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { records.append((start, object)) }
                }
            }
            return records.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    /// Claude Code: `user` records whose content is your text, not a tool result or a command echo.
    static func claude(_ url: URL, since: Date) -> [Prompt] {
        lines(url, markers: [#""type":"user""#], skip: [#""tool_result""#]).compactMap { record in
            guard record["type"] as? String == "user", record["isMeta"] as? Bool != true,
                  let when = date(record["timestamp"]), when >= since,
                  let message = record["message"] as? [String: Any] else { return nil }
            var text: String?
            if let string = message["content"] as? String { text = string }
            else if let parts = message["content"] as? [[String: Any]] {
                let texts = parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
                if texts.count == parts.count, !texts.isEmpty { text = texts.joined(separator: "\n") }
            }
            guard let text = clean(text) else { return nil }
            let project = (record["cwd"] as? String).map { ($0 as NSString).lastPathComponent }
            return Prompt(id: record["uuid"] as? String ?? "\(url.lastPathComponent)-\(when.timeIntervalSince1970)",
                          agent: "claude", text: text, date: when, project: project)
        }
    }

    /// Codex: `user` messages, minus the context Codex adds on its own (instructions, environment).
    static func codex(_ url: URL, since: Date) -> [Prompt] {
        var cwd: String?
        var result: [Prompt] = []
        for (index, record) in lines(url, markers: [#""role":"user""#, #""type":"turn_context""#, #""type":"session_meta""#]).enumerated() {
            let payload = record["payload"] as? [String: Any] ?? [:]
            if record["type"] as? String == "turn_context" || record["type"] as? String == "session_meta" {
                if let folder = payload["cwd"] as? String { cwd = folder }
            }
            guard record["type"] as? String == "response_item", payload["type"] as? String == "message",
                  payload["role"] as? String == "user", let when = date(record["timestamp"]), when >= since,
                  let parts = payload["content"] as? [[String: Any]] else { continue }
            let text = parts.filter { $0["type"] as? String == "input_text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
            guard let text = clean(text) else { continue }
            result.append(Prompt(id: "\(url.lastPathComponent)-\(index)", agent: "codex", text: text, date: when,
                                 project: cwd.map { ($0 as NSString).lastPathComponent }))
        }
        return result
    }

    /// Drops what the agent wrote itself: tagged context blocks, slash-command echoes, interruptions.
    static func clean(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text.hasPrefix("<") || text.hasPrefix("# AGENTS.md") || text.hasPrefix("[Request interrupted") || text.hasPrefix("Caveat:") { return nil }
        return text
    }
}
