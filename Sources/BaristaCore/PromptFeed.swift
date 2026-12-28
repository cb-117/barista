import Foundation

/// A read-only snapshot. File identity and offsets remain stable when a hook appends a prompt.
/// Each source contributes at most one candidate to the merge between page requests.
public struct PromptFeed: Sendable {
    private struct Source: Sendable {
        let url: URL
        let kind: HookAgent?
        let inode: ino_t
        var offset: Int64
        var upperBound: Date
        var head: Prompt?
        init?(_ url: URL, kind: HookAgent?) {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else { return nil }
            self.url = url
            self.kind = kind
            inode = info.st_ino
            offset = info.st_size
            upperBound = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + 1)
        }
    }
    private let since: Date
    private let agent: String?
    private let search: String
    private var sources: [Source] = []
    private var overlaps: [(prompt: Prompt, saved: Bool)] = []
    public private(set) var decodedCount = 0
    public var hasMore: Bool { !sources.isEmpty }

    public init(days: Int = 30, agent: String? = nil, search: String = "", home: URL? = nil,
                savedFolder: URL? = nil, now: Date = Date()) {
        since = now.addingTimeInterval(-Double(days) * 86400)
        self.agent = agent
        self.search = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = savedFolder ?? UsageLocations.dataDirectory
        if let saved = Source(PromptLog.savedURL(folder), kind: nil) { sources.append(saved) }
        let roots = home.map { [$0.appendingPathComponent(".claude/projects")] } ?? UsageLocations.claudeProjects
        let codex = home?.appendingPathComponent(".codex") ?? UsageLocations.codexHome
        for (kind, paths) in [(HookAgent.claude, roots), (.codex, ["sessions", "archived_sessions"].map(codex.appendingPathComponent))] {
            guard agent == nil || kind.rawValue == agent else { continue }
            for path in Set(paths) {
                sources += PromptLog.files(in: path, since: since).compactMap { Source($0, kind: kind) }
            }
        }
        sources.sort { $0.upperBound < $1.upperBound }
    }

    public mutating func next(limit: Int = 100) -> [Prompt] {
        var rows: [Prompt] = []
        while rows.count < limit, !sources.isEmpty, !Task.isCancelled {
            var source = sources.removeLast()
            if let prompt = source.head {
                source.head = nil
                if !duplicate(prompt, saved: source.kind == nil) { rows.append(prompt) }
            } else if let candidate = read(&source) {
                source.head = candidate
                source.upperBound = candidate.date
            }
            if source.head != nil || source.offset > 0 {
                // All other streams remain sorted. Most logs are exhausted before this page ends.
                var lower = 0, upper = sources.count
                while lower < upper {
                    let mid = (lower + upper) / 2
                    if sources[mid].upperBound <= source.upperBound { lower = mid + 1 } else { upper = mid }
                }
                sources.insert(source, at: lower)
            }
        }
        return rows
    }

    /// One hook and one native transcript may describe the same submission.
    private mutating func duplicate(_ prompt: Prompt, saved: Bool) -> Bool {
        guard prompt.agent == "claude" || prompt.agent == "codex" else { return false }
        overlaps.removeAll { abs($0.prompt.date.timeIntervalSince(prompt.date)) > 30 }
        if let index = overlaps.firstIndex(where: {
            $0.saved != saved && $0.prompt.agent == prompt.agent && $0.prompt.project == prompt.project && $0.prompt.text == prompt.text
        }) {
            overlaps.remove(at: index)
            return true
        }
        overlaps.append((prompt, saved))
        return false
    }

    private mutating func read(_ source: inout Source) -> Prompt? {
        let fd = open(source.url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { source.offset = 0; return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_ino == source.inode, info.st_size >= source.offset,
              info.st_mode & S_IFMT == S_IFREG else { source.offset = 0; return nil }
        var lines = ReverseLines(fd: fd, end: source.offset)
        while !Task.isCancelled, let (position, data) = lines.next() {
            source.offset = position
            if source.kind == .claude && data.range(of: Data("\"user\"".utf8)) == nil { continue }
            if source.kind == .codex && data.range(of: Data("\"input_text\"".utf8)) == nil { continue }
            guard let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let date = PromptLog.date(row["date"] ?? row["timestamp"]) else { continue }
            decodedCount += 1
            guard date >= since else { continue }
            let name: String
            var text: String?
            var folder = row["cwd"] as? String
            switch source.kind {
            case .claude:
                guard row["type"] as? String == "user", row["isMeta"] as? Bool != true,
                      let message = row["message"] as? [String: Any] else { continue }
                name = "claude"
                text = message["content"] as? String
                // A prompt can carry images or files. A tool's reply is not a prompt, even with text beside it.
                if let parts = message["content"] as? [[String: Any]], !parts.contains(where: { $0["type"] as? String == "tool_result" }) {
                    text = parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
                }
            case .codex:
                guard row["type"] as? String == "response_item", let payload = row["payload"] as? [String: Any],
                      payload["type"] as? String == "message", payload["role"] as? String == "user",
                      let parts = payload["content"] as? [[String: Any]] else { continue }
                name = "codex"
                text = parts.filter { $0["type"] as? String == "input_text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
                // Look behind this message for context without advancing the next page.
                var context = lines
                while let (pos, bytes) = context.next(), position - pos < 512 * 1024 {
                    guard let meta = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                          ["session_meta", "turn_context"].contains(meta["type"] as? String ?? "") else { continue }
                    folder = (meta["payload"] as? [String: Any])?["cwd"] as? String
                    break
                }
            case nil:
                guard let raw = row["agent"] as? String, HookAgent(rawValue: raw) != nil else { continue }
                name = raw
                text = row["text"] as? String
                folder = row["project"] as? String
            default: continue
            }
            guard agent == nil || name == agent, let text = PromptLog.clean(text) else { continue }
            let project = folder.map { ($0 as NSString).lastPathComponent }
            guard search.isEmpty || text.localizedCaseInsensitiveContains(search)
                    || project?.localizedCaseInsensitiveContains(search) == true else { continue }
            return Prompt(id: "\(name)-\(source.inode)-\(position)", agent: name, text: text, date: date, project: project)
        }
        source.offset = 0
        return nil
    }
}

/// Read from the tail in bounded chunks. Skip oversized tool payloads without retaining them.
private struct ReverseLines {
    let fd: Int32
    var end: Int64
    var buffer = Data()
    mutating func next() -> (Int64, Data)? {
        var line = Data()
        var tooLong = false
        while !Task.isCancelled {
            if buffer.isEmpty {
                guard end > 0 else { return line.isEmpty || tooLong ? nil : (0, line) }
                let count = min(Int(end), 16 * 1024)
                end -= Int64(count)
                buffer = Data(count: count)
                guard buffer.withUnsafeMutableBytes({ pread(fd, $0.baseAddress, count, end) }) == count else { return nil }
            }
            let newline = buffer.lastIndex(of: 10)
            let start = newline.map { $0 + 1 } ?? 0
            if buffer.count - start + line.count > 1_048_576 { tooLong = true }
            if !tooLong { line.insert(contentsOf: buffer[start...], at: 0) }
            buffer.removeSubrange((newline ?? 0)...)
            if newline != nil {
                if !line.isEmpty && !tooLong { return (end + Int64(start), line) }
                tooLong = false
                line.removeAll(keepingCapacity: false)
            }
        }
        return nil
    }
}
