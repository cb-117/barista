import Foundation

/// A user-authored prompt from a local transcript or a connected hook.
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
    public static func recent(days: Int = 30, limit: Int = 100, home: URL? = nil,
                              savedFolder: URL? = nil, now: Date = Date(), agent: String? = nil, search: String = "") -> [Prompt] {
        var feed = PromptFeed(days: days, agent: agent, search: search, home: home, savedFolder: savedFolder, now: now)
        return feed.next(limit: limit)
    }

    private static func policy(_ folder: URL) throws -> [String: Bool] {
        let file = folder.appendingPathComponent("prompt-settings.json")
        do { return try JSONDecoder().decode([String: Bool].self, from: Data(contentsOf: file)) }
        catch CocoaError.fileReadNoSuchFile { return [:] }
    }

    public static func enabled(_ agent: HookAgent, folder: URL = UsageLocations.dataDirectory) -> Bool {
        guard let settings = try? policy(folder) else { return false }
        if let value = settings[agent.rawValue] { return value }
        if [.cursor, .copilot, .grok].contains(agent), folder == UsageLocations.dataDirectory,
           let legacy = UserDefaults(suiteName: "com.connorbescos.barista")?.object(forKey: "savePrompts") as? Bool {
            return legacy
        }
        return true
    }

    public static func configure(_ agent: HookAgent, enabled: Bool, folder: URL = UsageLocations.dataDirectory) throws {
        var settings = try policy(folder)
        settings[agent.rawValue] = enabled
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(settings).write(to: folder.appendingPathComponent("prompt-settings.json"), options: .atomic)
    }

    static func savedURL(_ folder: URL) -> URL { folder.appendingPathComponent("prompts.jsonl") }

    /// Appends one prompt from a hook to Barista's own file on this Mac (owner-only permissions).
    public static func save(agent: HookAgent, text: String, project: String?, folder: URL = UsageLocations.dataDirectory, now: Date = Date()) {
        guard enabled(agent, folder: folder), let text = clean(text) else { return }
        let record: [String: Any] = ["agent": agent.rawValue, "date": ISO8601DateFormatter().string(from: now),
                                     "text": String(text.prefix(20_000)), "project": project ?? NSNull()]
        guard var line = try? JSONSerialization.data(withJSONObject: record) else { return }
        line.append(10)
        let url = savedURL(folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(url.path, O_APPEND | O_WRONLY | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              info.st_nlink == 1, fchmod(fd, 0o600) == 0 else { return }
        _ = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    }

    /// Deletes every saved prompt (the agents' own logs are untouched).
    @discardableResult
    public static func clearSaved(folder: URL = UsageLocations.dataDirectory) -> Bool {
        unlink(savedURL(folder).path) == 0 || errno == ENOENT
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
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return iso.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
    /// Drops what the agent wrote itself: tagged context blocks, slash-command echoes, interruptions.
    static func clean(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text.hasPrefix("<") || text.hasPrefix("# AGENTS.md") || text.hasPrefix("[Request interrupted") || text.hasPrefix("Caveat:") { return nil }
        return text
    }
}
