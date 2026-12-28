import Darwin
import Foundation

/// Token and session usage for Claude Code, Codex, and Cursor, computed from files on this Mac.
/// docs/USAGE.md is the specification; the Rust build implements the same rules.
public enum UsageAgent: String, CaseIterable, Sendable {
    case claude, codex, cursor
    public var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .cursor: "Cursor"
        }
    }
}

public enum UsagePeriod: String, CaseIterable, Sendable {
    case today, week, month, all
    public var label: String {
        switch self {
        case .today: "Today"
        case .week: "This week"
        case .month: "This month"
        case .all: "All time"
        }
    }
    /// Local midnight, Monday 00:00, the 1st at 00:00, or nil for all time.
    public func start(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        var calendar = calendar
        calendar.firstWeekday = 2
        switch self {
        case .today: return calendar.startOfDay(for: now)
        case .week: return calendar.dateInterval(of: .weekOfYear, for: now)?.start
        case .month: return calendar.dateInterval(of: .month, for: now)?.start
        case .all: return nil
        }
    }
}

/// Totals for an agent or one of its models within a period.
public struct UsageTotals: Sendable, Equatable {
    public var model = ""
    public var sessions = 0
    public var requests = 0
    public var turns = 0
    public var activeSeconds = 0
    public var inputTokens = 0
    public var outputTokens = 0
    public var cacheReadTokens = 0
    public var cacheWriteTokens = 0
    public var unpricedTokens = 0
    /// nil when there are tokens but none are priced, and always for Cursor.
    public var estimatedCost: Double? = 0
    public var totalTokens: Int { inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens }
}

public struct AgentUsage: Sendable, Equatable {
    public let agent: UsageAgent
    public var totals: UsageTotals
    public var models: [UsageTotals]
}

/// One project's usage within a period (docs/USAGE.md, "Projects and active time").
public struct ProjectUsage: Sendable, Equatable, Identifiable {
    /// Stored, not computed: Swift 6.1 (GitHub's Macs) drops the `??` fallback when it builds the key path
    /// SwiftUI reads this through, which crashed 0.2.0 for activity with no folder.
    public let id: String
    /// The Git repository (or folder); nil for activity with no folder.
    public let project: String?
    public let name: String
    /// activeSeconds is the project's active time; estimatedCost is nil when nothing is priced.
    public var totals: UsageTotals
    /// Agents with activity here; their activeSeconds is their own active time in this project.
    public var agents: [AgentUsage]
    public var days: [ProjectDay]
    /// Every agent's models together, in report order: (agent, model).
    public var modelOrder: [(UsageAgent, String)]

    init(project: String?, name: String, totals: UsageTotals, agents: [AgentUsage], days: [ProjectDay], modelOrder: [(UsageAgent, String)]) {
        id = project ?? "\u{0}unknown"
        self.project = project
        self.name = name
        self.totals = totals
        self.agents = agents
        self.days = days
        self.modelOrder = modelOrder
    }

    public var models: [(agent: UsageAgent, totals: UsageTotals)] {
        modelOrder.compactMap { agent, model in
            agents.first { $0.agent == agent }?.models.first { $0.model == model }.map { (agent, $0) }
        }
    }

    public static func == (a: ProjectUsage, b: ProjectUsage) -> Bool {
        guard a.project == b.project, a.name == b.name, a.totals == b.totals else { return false }
        guard a.agents == b.agents, a.days == b.days, a.modelOrder.count == b.modelOrder.count else { return false }
        return zip(a.modelOrder, b.modelOrder).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
    }
}

public struct ProjectDay: Sendable, Equatable {
    /// Local date, YYYY-MM-DD.
    public let date: String
    public var activeSeconds = 0
    public var totalTokens = 0
    public var estimatedCost: Double = 0
}

public struct PeriodUsage: Sendable, Equatable {
    public let period: UsagePeriod
    public let start: Date?
    public var agents: [AgentUsage]
    /// Active time with any agent, all projects together.
    public var activeSeconds = 0
    public var projects: [ProjectUsage] = []
    public var totalTokens: Int { agents.reduce(0) { $0 + $1.totals.totalTokens } }
    public var estimatedCost: Double { agents.reduce(0) { $0 + ($1.totals.estimatedCost ?? 0) } }
}

public struct UsageReport: Sendable, Equatable {
    public let generatedAt: Date
    public let periods: [PeriodUsage]
    /// Claude, ChatGPT (Codex), and Cursor plans, in that order.
    public let limits: [PlanLimits]
    public internal(set) var index: UsageIndex? = nil
    public static var estimateNote: String { "Costs are estimates at API list prices (checked \(UsagePricing.checkedOn)), not what a subscription charges." }
}

// MARK: - Locations

public enum UsageLocations {
    /// Barista's data folder: BARISTA_DATA_DIR, else ~/Library/Application Support/Barista.
    public static var dataDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["BARISTA_DATA_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Barista")
    }
    static var claudeProjects: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        if let configured = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !configured.isEmpty {
            return configured.split(separator: ",").map { URL(fileURLWithPath: String($0).trimmingCharacters(in: .whitespaces)).appendingPathComponent("projects") }
        }
        return [home.appendingPathComponent(".claude/projects"), home.appendingPathComponent(".config/claude/projects")]
    }
    static var codexHome: URL {
        if let configured = ProcessInfo.processInfo.environment["CODEX_HOME"], !configured.isEmpty { return URL(fileURLWithPath: configured) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    }
    static var cursorLog: URL { dataDirectory.appendingPathComponent("cursor-usage.jsonl") }
}

// MARK: - Prices

public struct ModelPrice: Codable, Sendable, Equatable {
    public let model: String
    public let input, output, cacheRead, cacheWrite5m, cacheWrite1h: Double
    /// What fast mode multiplies every rate by; nil when the model has no fast price.
    public var fast: Double?
}

/// The built-in table (ModelPrices.swift), updated once a day from LiteLLM's list (docs/USAGE.md).
public enum UsagePricing {
    public static let pricesURL = URL(string: "https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json")!
    static let fileName = "model-prices.json"
    static let maxAge: TimeInterval = 86400
    /// A failed download waits this long before the next try.
    static let retryAfter: TimeInterval = 3600
    /// Fewer entries than this means the download isn't the list we expect.
    static let minimumEntries = 50
    static let providers: Set<String> = ["anthropic", "openai", "gemini", "xai", "deepseek", "mistral"]

    public static let bundled: [ModelPrice] = (try? JSONDecoder().decode([ModelPrice].self, from: Data(ModelPrices.json.utf8))) ?? []

    /// The saved download, in the same format the Rust build writes.
    struct Saved: Codable {
        var fetchedAt: Double
        var prices: [ModelPrice]
    }

    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var loaded = false
        var table: [ModelPrice] = []
        var fetchedAt: Date?
        /// Normalized model → index into `table`, since every log bucket asks.
        var memo: [String: Int?] = [:]
        var lastTry: Date = .distantPast
    }
    private static let state = State()

    private static func withState<T>(_ body: (State) -> T) -> T {
        state.lock.lock()
        defer { state.lock.unlock() }
        if !state.loaded {
            state.loaded = true
            if let saved = readSaved() { apply(saved.prices, fetchedAt: Date(timeIntervalSince1970: saved.fetchedAt), to: state) }
            else { state.table = bundled }
        }
        return body(state)
    }
    private static func apply(_ downloaded: [ModelPrice], fetchedAt: Date?, to state: State) {
        state.table = merged(downloaded)
        state.fetchedAt = fetchedAt
        state.memo = [:]
    }

    /// The prices in use.
    public static var table: [ModelPrice] { withState { $0.table } }
    /// The date the estimates' prices were checked: the download's (UTC), else the built-in table's.
    public static var checkedOn: String {
        withState { state in
            guard let at = state.fetchedAt else { return ModelPrices.checkedOn }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.string(from: at)
        }
    }

    /// A log's model ID cut at the first `[` or `@`; "unknown" when nothing is left.
    public static func normalized(_ model: String) -> String {
        let id = String(model.prefix { $0 != "[" && $0 != "@" })
        return id.isEmpty ? "unknown" : id
    }
    /// The longest entry equal to the model or followed in it by "-".
    public static func price(for model: String) -> ModelPrice? {
        let id = normalized(model)
        return withState { state in
            if let index = state.memo[id] { return index.map { state.table[$0] } }
            let index = state.table.indices.filter { id == state.table[$0].model || id.hasPrefix(state.table[$0].model + "-") }
                .max { state.table[$0].model.count < state.table[$1].model.count }
            state.memo[id] = index
            return index.map { state.table[$0] }
        }
    }

    /// Downloaded entries replace built-in ones of the same model; built-in models the download lacks stay,
    /// and so does a built-in fast multiplier the download leaves out. A zero cache-write rate is unknown,
    /// not free (Barista 0.1.5 and earlier saved zeros for OpenAI): the built-in rate, else the input rate.
    static func merged(_ downloaded: [ModelPrice]) -> [ModelPrice] {
        let names = Set(downloaded.map(\.model))
        let builtIn = Dictionary(bundled.map { ($0.model, $0) }, uniquingKeysWith: { first, _ in first })
        return bundled.filter { !names.contains($0.model) } + downloaded.map { price in
            let old = builtIn[price.model]
            return ModelPrice(model: price.model, input: price.input, output: price.output, cacheRead: price.cacheRead,
                              cacheWrite5m: price.cacheWrite5m > 0 ? price.cacheWrite5m : old?.cacheWrite5m ?? price.input,
                              cacheWrite1h: price.cacheWrite1h > 0 ? price.cacheWrite1h : old?.cacheWrite1h ?? price.input,
                              fast: price.fast ?? old?.fast)
        }
    }

    /// LiteLLM's list → Barista's entries: first-party chat models priced per token, by their bare name
    /// (`gemini/gemini-4-neon` → `gemini-4-neon`; a bare key wins over a prefixed one). Short-context
    /// rates only. A missing cache-read or cache-write rate is the input rate, a missing 1-hour write
    /// rate the 5-minute one. The fast multiplier is the listed one, else the priority input rate's.
    public static func convert(litellm data: Data) -> [ModelPrice] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        func perMillion(_ entry: [String: Any], _ key: String) -> Double? {
            guard let number = entry[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            let value = number.doubleValue
            guard value.isFinite, value >= 0, value < 0.01 else { return nil }
            return (value * 1_000_000 * 1_000_000).rounded() / 1_000_000
        }
        var found: [String: (bare: Bool, price: ModelPrice)] = [:]
        for key in list.keys.sorted() {
            guard let entry = list[key] as? [String: Any], let provider = entry["litellm_provider"] as? String, providers.contains(provider),
                  let mode = entry["mode"] as? String, mode == "chat" || mode == "responses" else { continue }
            let bare = !key.contains("/")
            let model = key.hasPrefix(provider + "/") ? String(key.dropFirst(provider.count + 1)) : key
            guard !model.isEmpty, !model.contains("/"), model == normalized(model).trimmingCharacters(in: .whitespacesAndNewlines),
                  let input = perMillion(entry, "input_cost_per_token"), let output = perMillion(entry, "output_cost_per_token"),
                  input > 0, output > 0 else { continue }
            let write5m = perMillion(entry, "cache_creation_input_token_cost") ?? input
            let listed = ((entry["provider_specific_entry"] as? [String: Any])?["fast"] as? NSNumber)
                .flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0.doubleValue }
            let fast = listed ?? perMillion(entry, "input_cost_per_token_priority").map { ($0 / input * 1_000_000).rounded() / 1_000_000 }
            let price = ModelPrice(model: model, input: input, output: output,
                                   cacheRead: perMillion(entry, "cache_read_input_token_cost") ?? input,
                                   cacheWrite5m: write5m,
                                   cacheWrite1h: perMillion(entry, "cache_creation_input_token_cost_above_1hr") ?? write5m,
                                   fast: fast.flatMap { $0 >= 1 && $0 <= 20 ? $0 : nil })
            if let kept = found[model], kept.bare, !bare { continue }
            found[model] = (bare, price)
        }
        return found.keys.sorted().compactMap { found[$0]?.price }
    }

    static var savedURL: URL { UsageLocations.dataDirectory.appendingPathComponent(fileName) }

    static func readSaved() -> Saved? {
        guard let data = try? Data(contentsOf: savedURL), let saved = try? JSONDecoder().decode(Saved.self, from: data),
              saved.prices.count >= minimumEntries else { return nil }
        return saved
    }

    /// Downloads LiteLLM's price list when the saved copy is a day old (sending nothing but a standard
    /// HTTPS request), saves it, and switches to it. True when prices changed.
    @discardableResult
    public static func refreshIfDue(now: Date = Date()) async -> Bool {
        if let saved = readSaved(), (0..<maxAge).contains(now.timeIntervalSince1970 - saved.fetchedAt) { return false }
        let due = withState { state in
            guard now.timeIntervalSince(state.lastTry) >= retryAfter else { return false }
            state.lastTry = now
            return true
        }
        guard due else { return false }
        var request = URLRequest(url: pricesURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Barista/\(BaristaVersion.current)", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        // Downloaded to a file, so an oversized reply is refused without being held in memory.
        guard let (file, response) = try? await session.download(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
              response.url?.scheme == "https" else { return false }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size < 50_000_000,
              let data = try? Data(contentsOf: file) else { return false }
        let downloaded = convert(litellm: data)
        guard downloaded.count >= minimumEntries else { return false }
        let saved = Saved(fetchedAt: now.timeIntervalSince1970, prices: downloaded)
        try? FileManager.default.createDirectory(at: UsageLocations.dataDirectory, withIntermediateDirectories: true)
        if let encoded = try? JSONEncoder().encode(saved) { try? encoded.write(to: savedURL, options: .atomic) }
        return withState { state in
            let changed = merged(downloaded) != state.table
            apply(downloaded, fetchedAt: now, to: state)
            return changed
        }
    }

    /// Tests: price with `downloaded` merged in, as a download would.
    static func use(_ downloaded: [ModelPrice]?, fetchedAt: Date? = nil) {
        withState { state in
            if let downloaded { apply(downloaded, fetchedAt: fetchedAt, to: state) } else { state.table = bundled; state.fetchedAt = nil; state.memo = [:] }
        }
    }
}

// MARK: - Cache and parsing

/// Per-hour token counts: input, output, cache read, 5-minute writes, 1-hour writes, requests.
typealias Bucket = [Int]

private struct FileState: Codable {
    /// Raised when the parser learns something new. A log read by an older parser is read again while it
    /// still exists; a deleted log keeps what was counted, so history is never lost.
    static let currentFormat = 1
    var format = FileState.currentFormat
    var offset: Int = 0
    var agent: String
    /// Codex: the last counted total_token_usage (input, cached, output, reasoning, total, cache write).
    var previous: [Int]?
    var model: String?
    var session: String?
    /// Claude dedupe keys this file contributed.
    var keys: [String] = []
    /// "model\u{1f}session\u{1f}hour" → bucket.
    var buckets: [String: Bucket] = [:]
    /// The part of `buckets` sent in fast mode, under the same keys.
    var fastBuckets: [String: Bucket] = [:]
    /// Codex: requests are in fast mode, from the last thread_settings_applied line.
    var fast = false
    /// Codex: the newest plan limits this file reported.
    var limits: CodexLimitState?
    /// The folder the agent worked in (see Projects in docs/USAGE.md); nil until a line names one.
    var folder: String?
    /// Activity runs, [first, last] whole seconds, joined by the 15-minute rule as lines arrive.
    var runs: [[Int]] = []
    /// Codex: the folder came from a session_meta line.
    var sawSessionFolder = false

    init(agent: String) { self.agent = agent }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decodeIfPresent(Int.self, forKey: .format) ?? 0
        offset = try c.decode(Int.self, forKey: .offset)
        agent = try c.decode(String.self, forKey: .agent)
        previous = try c.decodeIfPresent([Int].self, forKey: .previous)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        session = try c.decodeIfPresent(String.self, forKey: .session)
        keys = try c.decodeIfPresent([String].self, forKey: .keys) ?? []
        buckets = try c.decodeIfPresent([String: Bucket].self, forKey: .buckets) ?? [:]
        fastBuckets = try c.decodeIfPresent([String: Bucket].self, forKey: .fastBuckets) ?? [:]
        fast = try c.decodeIfPresent(Bool.self, forKey: .fast) ?? false
        limits = try c.decodeIfPresent(CodexLimitState.self, forKey: .limits)
        folder = try c.decodeIfPresent(String.self, forKey: .folder)
        runs = try c.decodeIfPresent([[Int]].self, forKey: .runs) ?? []
        sawSessionFolder = try c.decodeIfPresent(Bool.self, forKey: .sawSessionFolder) ?? false
    }

    mutating func setFolder(_ value: Any?) {
        if folder == nil, let value = value as? String, !value.isEmpty { folder = value }
    }

    /// Extends the last run when `time` follows it within 15 minutes; otherwise starts a new one.
    /// Runs may overlap or arrive out of order; the report joins them again.
    mutating func addActivity(_ time: Date) {
        let second = Int(floor(time.timeIntervalSince1970))
        if let last = runs.last, last.count == 2 {
            if second >= last[1] && second - last[1] <= UsageStore.idleGap { runs[runs.count - 1][1] = second; return }
            if second >= last[0] && second <= last[1] { return }
        }
        runs.append([second, second])
    }
}

private struct CacheFile: Codable {
    var version = 4
    var files: [String: FileState] = [:]
}

public enum UsageStore {
    static let separator: Character = "\u{1f}"
    /// Activity this close together (seconds) counts as one stretch of work.
    static let idleGap = 900

    /// Reads new log lines into the cache, then reports the requested periods.
    public static func report(periods: [UsagePeriod], now: Date = Date(), calendar: Calendar = .current) -> UsageReport {
        let cache = refreshedCache()
        return build(cache: cache, cursor: readCursorLog(), periods: periods, now: now, calendar: calendar)
    }

    private static var cacheURL: URL { UsageLocations.dataDirectory.appendingPathComponent("usage-cache.json") }

    private static func refreshedCache() -> CacheFile {
        var cache = (try? Data(contentsOf: cacheURL)).flatMap { try? JSONDecoder().decode(CacheFile.self, from: $0) } ?? CacheFile()
        if cache.version != CacheFile().version { cache = CacheFile() }
        var logs: [(path: String, agent: UsageAgent)] = []
        for root in UsageLocations.claudeProjects { logs += jsonl(under: root).map { ($0, .claude) } }
        for folder in ["sessions", "archived_sessions"] {
            logs += jsonl(under: UsageLocations.codexHome.appendingPathComponent(folder)).map { ($0, .codex) }
        }
        logs.sort { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
        var seen = Set(cache.files.values.flatMap(\.keys))
        var changed = false
        // Logs an older version read are read again. Forget all of them before reading any: copies of a
        // request in several logs are counted once, and which log counts it may change.
        var visited = Set<String>()
        var outdated = Set<String>()
        for (path, agent) in logs {
            let key = cacheKey(path: path, agent: agent)
            guard visited.insert(key).inserted, let state = cache.files[key], state.format < FileState.currentFormat else { continue }
            if hasCompleteLine(path) {
                seen.subtract(state.keys)
                cache.files[key] = FileState(agent: agent.rawValue)
                changed = true
            } else {
                outdated.insert(key)  // Nothing to read yet: keep the old counts.
            }
        }
        visited = []
        for (path, agent) in logs {
            // Codex moves a conversation's log when it's archived; its file name stays, so the
            // cache entry follows it instead of counting it twice. Two copies: the first one wins.
            let key = cacheKey(path: path, agent: agent)
            guard visited.insert(key).inserted, !outdated.contains(key) else { continue }
            guard let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue else { continue }
            var state = cache.files[key] ?? FileState(agent: agent.rawValue)
            if size < state.offset {
                // Emptied or rewritten: forget what this file contributed and read it again.
                seen.subtract(state.keys)
                state = FileState(agent: agent.rawValue)
                cache.files[key] = state
                changed = true
            }
            guard size > state.offset else { continue }
            if read(path: path, agent: agent, state: &state, seen: &seen) {
                cache.files[key] = state
                changed = true
            }
        }
        if changed { save(cache) }
        return cache
    }

    /// Claude logs by path; Codex logs by file name, which survives archiving.
    private static func cacheKey(path: String, agent: UsageAgent) -> String {
        agent == .codex ? "codex/" + URL(fileURLWithPath: path).lastPathComponent : path
    }

    private static func save(_ cache: CacheFile) {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? FileManager.default.createDirectory(at: UsageLocations.dataDirectory, withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: .atomic)
    }

    private static func jsonl(under root: URL) -> [String] {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        var paths: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { paths.append(url.path) }
        }
        return paths
    }

    private static func hasCompleteLine(_ path: String) -> Bool {
        guard let file = fopen(path, "r") else { return false }
        defer { fclose(file) }
        var buffer: UnsafeMutablePointer<CChar>?
        var capacity = 0
        defer { free(buffer) }
        let count = getline(&buffer, &capacity, file)
        guard count > 0, let buffer else { return false }
        return buffer[count - 1] == 10
    }

    /// Reads complete lines after `state.offset`. Returns false if nothing new could be read.
    private static func read(path: String, agent: UsageAgent, state: inout FileState, seen: inout Set<String>) -> Bool {
        guard let file = fopen(path, "r") else { return false }
        defer { fclose(file) }
        let start = state.offset
        guard fseeko(file, off_t(start), SEEK_SET) == 0 else { return false }
        var buffer: UnsafeMutablePointer<CChar>?
        var capacity = 0
        defer { free(buffer) }
        let fallbackSession = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        while true {
            let count = getline(&buffer, &capacity, file)
            // The writer may still be appending. Resume at the start of that line next time.
            guard count > 0, let buffer, buffer[count - 1] == 10 else { break }
            state.offset += count
            if count > 1 {
                autoreleasepool {
                    let line = Data(bytes: buffer, count: count - 1)
                    switch agent {
                    case .claude: readClaude(line, session: fallbackSession, state: &state, seen: &seen)
                    case .codex: readCodex(line, session: fallbackSession, state: &state)
                    case .cursor: break
                    }
                }
            }
        }
        return state.offset != start
    }

    private static func contains(_ line: Data, _ needle: String) -> Bool { line.range(of: Data(needle.utf8)) != nil }

    private static func readClaude(_ line: Data, session fallback: String, state: inout FileState, seen: inout Set<String>) {
        guard contains(line, "\"timestamp\"") || contains(line, "\"cwd\""),
              let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
        state.setFolder(object["cwd"])
        let type = object["type"] as? String
        guard type == "user" || type == "assistant", let time = (object["timestamp"] as? String).flatMap(parseDate) else { return }
        state.addActivity(time)
        guard type == "assistant",
              let message = object["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any],
              let model = message["model"] as? String, model != "<synthetic>" else { return }
        if let id = message["id"] as? String {
            let key = id + ":" + (object["requestId"] as? String ?? "")
            guard seen.insert(key).inserted else { return }
            state.keys.append(key)
        }
        let number = { (key: String, from: [String: Any]) -> Int in (from[key] as? NSNumber)?.intValue ?? 0 }
        var write5m = number("cache_creation_input_tokens", usage), write1h = 0
        if let split = usage["cache_creation"] as? [String: Any] {
            write5m = number("ephemeral_5m_input_tokens", split)
            write1h = number("ephemeral_1h_input_tokens", split)
        }
        add([number("input_tokens", usage), number("output_tokens", usage), number("cache_read_input_tokens", usage), write5m, write1h, 1],
            model: model, session: object["sessionId"] as? String ?? fallback, time: time, fast: usage["speed"] as? String == "fast", to: &state)
    }

    private static func readCodex(_ line: Data, session fallback: String, state: inout FileState) {
        guard contains(line, "token_count") || contains(line, "turn_context") || contains(line, "session_meta") || contains(line, "user_message")
                || contains(line, "thread_settings_applied"),
              let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let payload = object["payload"] as? [String: Any] else { return }
        switch object["type"] as? String {
        case "session_meta":
            state.session = payload["id"] as? String ?? payload["session_id"] as? String
            if !state.sawSessionFolder, let cwd = payload["cwd"] as? String, !cwd.isEmpty {
                // A session_meta folder wins over one taken from an earlier turn_context.
                state.folder = cwd
                state.sawSessionFolder = true
            }
        case "turn_context":
            if let model = payload["model"] as? String { state.model = model }
            state.setFolder(payload["cwd"])
        case "event_msg":
            let kind = payload["type"] as? String
            if kind == "thread_settings_applied" {
                let tier = (payload["thread_settings"] as? [String: Any])?["service_tier"] as? String
                state.fast = tier == "priority" || tier == "fast" || tier == "ultrafast"
                return
            }
            guard kind == "token_count" || kind == "user_message",
                  let time = (object["timestamp"] as? String).flatMap(parseDate) else { return }
            state.addActivity(time)
            guard kind == "token_count" else { return }
            // Limits count even when the token totals repeat.
            if let limits = CodexLimitState(payload["rate_limits"], at: time), limits.observedAt >= (state.limits?.observedAt ?? 0) {
                state.limits = limits
            }
            guard let total = (payload["info"] as? [String: Any])?["total_token_usage"] as? [String: Any] else { return }
            var values = ["input_tokens", "cached_input_tokens", "output_tokens", "reasoning_output_tokens", "total_tokens"]
                .map { (total[$0] as? NSNumber)?.intValue ?? 0 }
            // A report without this running total leaves it where it was.
            values.append((total["cache_write_input_tokens"] as? NSNumber)?.intValue ?? state.previous?.last ?? 0)
            var delta = values
            if let previous = state.previous {
                guard values[4] > previous[4] else { return }  // A repeated report.
                delta = zip(values, previous).map { $0 - $1 }
            }
            // input_tokens includes both cached and cache-write tokens. Writes reported later than their
            // input wait for the next new input, so no token counts twice.
            let written = min(max(0, delta[5]), max(0, delta[0] - delta[1]))
            values[5] -= max(0, delta[5]) - written
            state.previous = values
            add([max(0, delta[0] - delta[1] - written), delta[2], delta[1], written, 0, 1],
                model: state.model ?? "unknown", session: state.session ?? fallback, time: time, fast: state.fast, to: &state)
        default: break
        }
    }

    private static func add(_ counts: Bucket, model: String, session: String, time: Date, fast: Bool, to state: inout FileState) {
        // Quarter-hour buckets line up with every time zone's midnight (some are offset by 30 or 45 minutes).
        let hour = Int(floor(time.timeIntervalSince1970 / 900)) * 900
        let key = "\(UsagePricing.normalized(model))\(separator)\(session)\(separator)\(hour)"
        let existing = state.buckets[key] ?? [0, 0, 0, 0, 0, 0]
        state.buckets[key] = zip(existing, counts).map { $0 + $1 }
        if fast { state.fastBuckets[key] = zip(state.fastBuckets[key] ?? [0, 0, 0, 0, 0, 0], counts).map { $0 + $1 } }
    }

    /// A bucket's counts followed by the fast-mode part of its five token counts, as reports sum them.
    private static func withFast(_ counts: Bucket, _ key: String, _ state: FileState) -> Bucket {
        counts + (state.fastBuckets[key]?.prefix(5) ?? [0, 0, 0, 0, 0])
    }

    // MARK: Cursor

    struct CursorRecord {
        let conversation, generation, event: String
        let model: String?
        let project: String?
        let time: Date
    }

    /// Appends one line for a Cursor hook event. Never throws: tracking must not disturb Cursor.
    /// `project` is the first of Cursor's workspace roots.
    public static func recordCursor(event: String, conversation: String, generation: String, model: String?, status: String?, project: String? = nil) {
        var record: [String: Any] = ["conversation": conversation, "event": event, "generation": generation, "ts": formatDate(Date())]
        if let model, !model.isEmpty { record["model"] = model }
        if let project, !project.isEmpty { record["project"] = project }
        if let status, !status.isEmpty { record["status"] = status }
        guard var data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        data.append(10)
        try? FileManager.default.createDirectory(at: UsageLocations.dataDirectory, withIntermediateDirectories: true)
        let fd = open(UsageLocations.cursorLog.path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        // One write per record, so concurrent hooks never interleave lines.
        _ = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
    }

    static func readCursorLog() -> [CursorRecord] {
        guard let data = try? Data(contentsOf: UsageLocations.cursorLog) else { return [] }
        return data.split(separator: 10).compactMap { line in
            guard let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  let conversation = object["conversation"] as? String, let generation = object["generation"] as? String,
                  let event = object["event"] as? String, let time = (object["ts"] as? String).flatMap(parseDate) else { return nil }
            return CursorRecord(conversation: conversation, generation: generation, event: event, model: object["model"] as? String,
                                project: (object["project"] as? String).flatMap { $0.isEmpty ? nil : $0 }, time: time)
        }
    }

    // MARK: Report

    private struct Accumulator {
        /// A bucket's counts, then the fast-mode part of its five token counts (`withFast`).
        var counts: Bucket = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        var sessions = Set<String>()
        var turns = 0
        var activeSeconds = 0
    }

    private static func build(cache: CacheFile, cursor: [CursorRecord], periods: [UsagePeriod], now: Date, calendar: Calendar) -> UsageReport {
        // Flatten buckets once: (agent, model, session, hour, counts).
        var rows: [(agent: UsageAgent, model: String, session: String, hour: Date, counts: Bucket)] = []
        for state in cache.files.values {
            guard let agent = UsageAgent(rawValue: state.agent) else { continue }
            for (key, counts) in state.buckets {
                let parts = key.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 3, let hour = Double(parts[2]) else { continue }
                rows.append((agent, UsagePricing.normalized(parts[0]), parts[1], Date(timeIntervalSince1970: hour), withFast(counts, key, state)))
            }
        }
        // Cursor turns: one per generation with a stop.
        var prompts: [String: Date] = [:]
        var turns: [String: (conversation: String, model: String, stop: Date, active: Int)] = [:]
        for record in cursor where record.event == "prompt" { prompts[record.generation] = prompts[record.generation] ?? record.time }
        var promptModels: [String: String] = [:]
        for record in cursor where record.event == "prompt" { if let model = record.model { promptModels[record.generation] = model } }
        for record in cursor where record.event == "stop" && turns[record.generation] == nil {
            let active = prompts[record.generation].map { Int(min(max(0, record.time.timeIntervalSince($0)), 14400)) } ?? 0
            let model = record.model ?? promptModels[record.generation] ?? "unknown"
            turns[record.generation] = (record.conversation, UsagePricing.normalized(model), record.time, active)
        }

        var roots: [String: String] = [:]
        let result = periods.map { period -> PeriodUsage in
            let start = period.start(now: now, calendar: calendar)
            let inPeriod = { (date: Date) in (start.map { date >= $0 } ?? true) && date <= now }
            var agents: [AgentUsage] = []
            for agent in UsageAgent.allCases {
                var models: [String: Accumulator] = [:]
                var sessions = Set<String>()
                if agent == .cursor {
                    for turn in turns.values where inPeriod(turn.stop) {
                        models[turn.model, default: Accumulator()].turns += 1
                        models[turn.model, default: Accumulator()].activeSeconds += turn.active
                        models[turn.model, default: Accumulator()].sessions.insert(turn.conversation)
                    }
                    for record in cursor where inPeriod(record.time) { sessions.insert(record.conversation) }
                } else {
                    for row in rows where row.agent == agent && inPeriod(row.hour) {
                        models[row.model, default: Accumulator()].counts = zip(models[row.model, default: Accumulator()].counts, row.counts).map { $0 + $1 }
                        models[row.model, default: Accumulator()].sessions.insert(row.session)
                        sessions.insert(row.session)
                    }
                }
                var modelTotals = models.map { name, accumulator in totals(name, accumulator, agent: agent) }
                modelTotals.sort { a, b in
                    if a.totalTokens != b.totalTokens { return a.totalTokens > b.totalTokens }
                    if a.turns != b.turns { return a.turns > b.turns }
                    return a.model < b.model
                }
                var total = UsageTotals()
                total.sessions = sessions.count
                for model in modelTotals {
                    total.requests += model.requests
                    total.turns += model.turns
                    total.activeSeconds += model.activeSeconds
                    total.inputTokens += model.inputTokens
                    total.outputTokens += model.outputTokens
                    total.cacheReadTokens += model.cacheReadTokens
                    total.cacheWriteTokens += model.cacheWriteTokens
                    total.unpricedTokens += model.unpricedTokens
                }
                if agent == .cursor {
                    total.estimatedCost = nil
                } else {
                    let cost = modelTotals.compactMap(\.estimatedCost).reduce(0, +)
                    total.estimatedCost = total.totalTokens > 0 && total.unpricedTokens == total.totalTokens ? nil : rounded(cost)
                }
                agents.append(AgentUsage(agent: agent, totals: total, models: modelTotals))
            }
            var usage = PeriodUsage(period: period, start: start, agents: agents)
            var timeByAgent: [UsageAgent: Int] = [:]
            (usage.projects, usage.activeSeconds, timeByAgent) = projects(files: cache.files.values, cursor: cursor, turns: turns, prompts: prompts,
                                                             start: start, now: now, calendar: calendar, roots: &roots)
            for index in usage.agents.indices where usage.agents[index].agent != .cursor {
                let agent = usage.agents[index].agent
                usage.agents[index].totals.activeSeconds = timeByAgent[agent] ?? 0
            }
            return usage
        }
        // Your ChatGPT account, or Codex's logs: whichever was observed last (the account on a tie).
        let codexLogs = cache.files.values.compactMap(\.limits).max { $0.observedAt < $1.observedAt }?.limits(now: now)
        let codex = [CodexAccount.current(now: now), codexLogs].compactMap { $0 }
            .max { ($0.observedAt ?? .distantPast) < ($1.observedAt ?? .distantPast) }
        let limits = [ClaudeLimits.current(now: now),
                      codex ?? .unavailable(.codex, name: "ChatGPT plan"),
                      .unavailable(.cursor, name: "Cursor")]
        var report = UsageReport(generatedAt: now, periods: result, limits: limits)
        if periods.contains(.all) {
            var index = UsageIndex()
            for file in cache.files.values {
                guard let agent = UsageAgent(rawValue: file.agent) else { continue }
                let project = file.folder.flatMap { roots[$0] } ?? ""
                for span in file.runs where span.count == 2 {
                    index.runs.append(.init(agent: agent, project: project, start: span[0], end: span[1]))
                }
                for (key, counts) in file.buckets where counts.count == 6 {
                    let parts = key.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
                    guard parts.count == 3, let seconds = Double(parts[2]) else { continue }
                    let price = UsagePricing.price(for: parts[0]).map { listCost(withFast(counts, key, file), $0) / 1_000_000 }
                    index.events.append(.init(agent: agent, project: project, model: UsagePricing.normalized(parts[0]), session: parts[1],
                        date: Date(timeIntervalSince1970: seconds), tokens: counts.prefix(5).reduce(0, +),
                        reads: counts[2], input: counts[0], cost: price, output: counts[1], writes: counts[3] + counts[4], turns: counts[5]))
                }
            }
            var folders = [String: String]()
            for record in cursor where folders[record.conversation] == nil {
                if let path = record.project { folders[record.conversation] = roots[path] }
            }
            for record in cursor {
                let second = Int(record.time.timeIntervalSince1970)
                let project = folders[record.conversation] ?? ""
                index.runs.append(.init(agent: .cursor, project: project, start: second, end: second))
                if record.event == "prompt" {
                    index.events.append(.init(agent: .cursor, project: project, model: turns[record.generation]?.model ?? record.model ?? "unknown",
                        session: record.conversation, date: record.time, tokens: 0, reads: 0, input: 0, cost: nil))
                }
            }
            for (generation, turn) in turns {
                let project = folders[turn.conversation] ?? ""
                if let date = prompts[generation] {
                    let first = Int(date.timeIntervalSince1970)
                    index.runs.append(.init(agent: .cursor, project: project, start: first, end: first + turn.active))
                }
                index.events.append(.init(agent: .cursor, project: project, model: turn.model, session: turn.conversation,
                    date: turn.stop, tokens: 0, reads: 0, input: 0, cost: nil, turns: 1))
            }
            report.index = index
        }
        return report
    }

    // MARK: Projects

    /// The Git repository holding `folder` (a linked worktree counts as its main checkout), else the folder.
    static func projectRoot(_ folder: String) -> String {
        var path = folder
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        let files = FileManager.default
        // A folder that's gone is its own project (it may have been a repository once).
        guard files.fileExists(atPath: path) else { return path }
        var directory = path
        while !directory.isEmpty {
            let git = (directory as NSString).appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if files.fileExists(atPath: git, isDirectory: &isDirectory) {
                if isDirectory.boolValue { return directory }
                let first = (try? String(contentsOfFile: git, encoding: .utf8))?.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                guard first.hasPrefix("gitdir:") else { return directory }
                var target = first.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                if !target.hasPrefix("/") { target = (directory as NSString).appendingPathComponent(target) }
                // Resolve "." and ".." by path alone, so ../main/.git/worktrees/x finds the main checkout.
                var parts: [String] = []
                for (index, part) in target.split(separator: "/", omittingEmptySubsequences: false).map(String.init).enumerated() {
                    if part == "." || (part.isEmpty && index > 0) { continue }
                    if part == "..", parts.count > 1 { parts.removeLast(); continue }
                    parts.append(part)
                }
                if let index = parts.indices.dropLast().first(where: { parts[$0] == ".git" && parts[$0 + 1] == "worktrees" }) {
                    let main = parts[..<index].joined(separator: "/")
                    return main.isEmpty ? "/" : main
                }
                return directory
            }
            let parent = (directory as NSString).deletingLastPathComponent
            if parent == directory { break }
            directory = parent
        }
        return path
    }

    /// Joins spans whose gap is at most `idleGap`; the result is sorted and disjoint.
    static func joined(_ spans: [(Int, Int)]) -> [(Int, Int)] {
        var result: [(Int, Int)] = []
        for span in spans.sorted(by: { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }) {
            if let last = result.last, span.0 - last.1 <= idleGap {
                result[result.count - 1].1 = max(last.1, span.1)
            } else {
                result.append(span)
            }
        }
        return result
    }

    private static func clippedSeconds(_ runs: [(Int, Int)], from start: Int?, to end: Int) -> Int {
        let from = start ?? Int.min
        var total = 0
        for run in runs {
            let first = max(run.0, from), last = min(run.1, end)
            if last > first { total += last - first }
        }
        return total
    }

    private struct ProjectAccumulator {
        var spans: [UsageAgent: [(Int, Int)]] = [:]
        var agents: [UsageAgent: Accumulator] = [:]
        var models: [String: Accumulator] = [:]
        var sessions = Set<String>()
        var dayTokens: [String: (tokens: Int, cost: Double)] = [:]
    }

    private static func projects(files: Dictionary<String, FileState>.Values, cursor: [CursorRecord],
                                 turns: [String: (conversation: String, model: String, stop: Date, active: Int)], prompts: [String: Date],
                                 start: Date?, now: Date, calendar: Calendar, roots: inout [String: String]) -> ([ProjectUsage], Int, [UsageAgent: Int]) {
        let inPeriod = { (date: Date) in (start.map { date >= $0 } ?? true) && date <= now }
        let unknown = "\u{0}"
        func key(_ folder: String?) -> String {
            guard let folder, !folder.isEmpty else { return unknown }
            if let root = roots[folder] { return root }
            let root = projectRoot(folder)
            roots[folder] = root
            return root
        }
        let dayFormat = DateFormatter()
        dayFormat.calendar = calendar
        dayFormat.timeZone = calendar.timeZone
        dayFormat.locale = Locale(identifier: "en_US_POSIX")
        dayFormat.dateFormat = "yyyy-MM-dd"

        // Borrow the dictionary value so growing spans and session sets stay uniquely owned.
        func accumulate(_ state: FileState, agent: UsageAgent, into entry: inout ProjectAccumulator) {
            entry.spans[agent, default: []] += state.runs.compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }
            for (bucketKey, counts) in state.buckets {
                let parts = bucketKey.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 3, let seconds = Double(parts[2]) else { continue }
                let hour = Date(timeIntervalSince1970: seconds)
                guard inPeriod(hour) else { continue }
                let model = UsagePricing.normalized(parts[0]), session = parts[1]
                let counts = withFast(counts, bucketKey, state)
                let modelKey = agent.rawValue + "\u{1f}" + model
                entry.models[modelKey, default: Accumulator()].counts = zip(entry.models[modelKey, default: Accumulator()].counts, counts).map { $0 + $1 }
                entry.models[modelKey, default: Accumulator()].sessions.insert(session)
                entry.agents[agent, default: Accumulator()].counts = zip(entry.agents[agent, default: Accumulator()].counts, counts).map { $0 + $1 }
                entry.agents[agent, default: Accumulator()].sessions.insert(session)
                entry.sessions.insert(agent.rawValue + ":" + session)
                let day = dayFormat.string(from: hour)
                let tokens = counts[0] + counts[1] + counts[2] + counts[3] + counts[4]
                let cost = UsagePricing.price(for: model).map { listCost(counts, $0) / 1_000_000 } ?? 0
                entry.dayTokens[day, default: (0, 0)].tokens += tokens
                entry.dayTokens[day, default: (0, 0)].cost += cost
            }
        }

        var all: [String: ProjectAccumulator] = [:]
        for state in files {
            guard let agent = UsageAgent(rawValue: state.agent) else { continue }
            accumulate(state, agent: agent, into: &all[key(state.folder), default: ProjectAccumulator()])
        }

        // Cursor: a conversation's folder is the first one any of its records names.
        var conversationFolder: [String: String] = [:]
        for record in cursor { if conversationFolder[record.conversation] == nil, let folder = record.project { conversationFolder[record.conversation] = folder } }
        for record in cursor {
            let project = key(conversationFolder[record.conversation])
            let second = Int(floor(record.time.timeIntervalSince1970))
            all[project, default: ProjectAccumulator()].spans[.cursor, default: []].append((second, second))
            if inPeriod(record.time) {
                all[project, default: ProjectAccumulator()].sessions.insert("cursor:" + record.conversation)
                all[project, default: ProjectAccumulator()].agents[.cursor, default: Accumulator()].sessions.insert(record.conversation)
            }
        }
        for (generation, turn) in turns {
            let project = key(conversationFolder[turn.conversation])
            if let prompt = prompts[generation] {
                let from = Int(floor(prompt.timeIntervalSince1970))
                all[project, default: ProjectAccumulator()].spans[.cursor, default: []].append((from, from + turn.active))
            }
            guard inPeriod(turn.stop) else { continue }
            let modelKey = UsageAgent.cursor.rawValue + "\u{1f}" + turn.model
            all[project, default: ProjectAccumulator()].models[modelKey, default: Accumulator()].turns += 1
            all[project, default: ProjectAccumulator()].models[modelKey, default: Accumulator()].activeSeconds += turn.active
            all[project, default: ProjectAccumulator()].models[modelKey, default: Accumulator()].sessions.insert(turn.conversation)
            all[project, default: ProjectAccumulator()].agents[.cursor, default: Accumulator()].turns += 1
            all[project, default: ProjectAccumulator()].agents[.cursor, default: Accumulator()].activeSeconds += turn.active
        }

        let from = start.map { Int(floor($0.timeIntervalSince1970)) }
        let to = Int(floor(now.timeIntervalSince1970))
        var result: [ProjectUsage] = []
        var everything: [(Int, Int)] = []
        for (project, entry) in all {
            let spans = entry.spans.values.flatMap { $0 }
            everything += spans
            let runs = joined(spans)
            var agents: [AgentUsage] = []
            for agent in UsageAgent.allCases {
                let accumulator = entry.agents[agent] ?? Accumulator()
                var total = totals("", accumulator, agent: agent)
                total.model = ""
                total.activeSeconds = clippedSeconds(joined(entry.spans[agent] ?? []), from: from, to: to)
                total.unpricedTokens = agent == .cursor ? 0 : agentUnpriced(entry, agent: agent)
                total.estimatedCost = agent == .cursor ? nil : agentCost(entry, agent: agent)
                guard total.sessions > 0 || total.requests > 0 || total.turns > 0 || total.activeSeconds > 0 else { continue }
                agents.append(AgentUsage(agent: agent, totals: total, models: []))
            }
            var models = entry.models.map { modelKey, accumulator -> (UsageAgent, UsageTotals) in
                let parts = modelKey.split(separator: "\u{1f}", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                let agent = UsageAgent(rawValue: parts[0]) ?? .claude
                return (agent, totals(parts[1], accumulator, agent: agent))
            }
            models.sort { a, b in
                if a.1.totalTokens != b.1.totalTokens { return a.1.totalTokens > b.1.totalTokens }
                if a.1.turns != b.1.turns { return a.1.turns > b.1.turns }
                if a.1.model != b.1.model { return a.1.model < b.1.model }
                return a.0.rawValue < b.0.rawValue
            }
            var total = UsageTotals()
            total.sessions = entry.sessions.count
            total.activeSeconds = clippedSeconds(runs, from: from, to: to)
            var cost = 0.0
            for agent in agents {
                total.requests += agent.totals.requests
                total.turns += agent.totals.turns
                total.inputTokens += agent.totals.inputTokens
                total.outputTokens += agent.totals.outputTokens
                total.cacheReadTokens += agent.totals.cacheReadTokens
                total.cacheWriteTokens += agent.totals.cacheWriteTokens
                total.unpricedTokens += agent.totals.unpricedTokens
                cost += agent.totals.estimatedCost ?? 0
            }
            total.estimatedCost = total.totalTokens - total.unpricedTokens > 0 ? rounded(cost) : nil
            guard total.sessions > 0 || total.requests > 0 || total.turns > 0 || total.activeSeconds > 0 else { continue }

            // Days: active time split at local midnight, tokens by each bucket's local date.
            var days: [String: ProjectDay] = [:]
            for run in runs {
                var cursor = max(run.0, from ?? Int.min)
                let end = min(run.1, to)
                while cursor < end {
                    let date = Date(timeIntervalSince1970: TimeInterval(cursor))
                    let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)).map { Int($0.timeIntervalSince1970) } ?? end
                    let stop = min(end, max(next, cursor + 1))
                    let day = dayFormat.string(from: date)
                    days[day, default: ProjectDay(date: day)].activeSeconds += stop - cursor
                    cursor = stop
                }
            }
            for (day, value) in entry.dayTokens {
                days[day, default: ProjectDay(date: day)].totalTokens += value.tokens
                days[day, default: ProjectDay(date: day)].estimatedCost += value.cost
            }
            let dayList = days.values
                .filter { $0.activeSeconds > 0 || $0.totalTokens > 0 }
                .map { day -> ProjectDay in var day = day; day.estimatedCost = rounded(day.estimatedCost); return day }
                .sorted { $0.date < $1.date }

            let path = project == unknown ? nil : project
            let name = path.map { ($0 as NSString).lastPathComponent } ?? "Unknown"
            // Each agent carries its own models; the JSON lists them together, sorted as above.
            let withModels = agents.map { agent in
                AgentUsage(agent: agent.agent, totals: agent.totals, models: models.filter { $0.0 == agent.agent }.map(\.1))
            }
            result.append(ProjectUsage(project: path, name: name, totals: total, agents: withModels, days: dayList,
                                       modelOrder: models.map { ($0.0, $0.1.model) }))
        }
        result.sort { a, b in
            if (a.project == nil) != (b.project == nil) { return b.project == nil }
            if a.totals.activeSeconds != b.totals.activeSeconds { return a.totals.activeSeconds > b.totals.activeSeconds }
            if a.totals.totalTokens != b.totals.totalTokens { return a.totals.totalTokens > b.totals.totalTokens }
            if a.totals.turns != b.totals.turns { return a.totals.turns > b.totals.turns }
            if a.name != b.name { return a.name < b.name }
            return (a.project ?? "") < (b.project ?? "")
        }
        let times = Dictionary(uniqueKeysWithValues: UsageAgent.allCases.map { agent in
            let spans = all.values.flatMap { $0.spans[agent] ?? [] }
            return (agent, clippedSeconds(joined(spans), from: from, to: to))
        })
        return (result, clippedSeconds(joined(everything), from: from, to: to), times)
    }

    private static func agentUnpriced(_ entry: ProjectAccumulator, agent: UsageAgent) -> Int {
        entry.models.filter { $0.key.hasPrefix(agent.rawValue + "\u{1f}") }.reduce(0) { sum, item in
            let model = String(item.key.split(separator: "\u{1f}", maxSplits: 1, omittingEmptySubsequences: false)[1])
            return sum + (UsagePricing.price(for: model) == nil ? item.value.counts[0...4].reduce(0, +) : 0)
        }
    }

    /// The priced part's cost, or nil when none of this agent's tokens in the project are priced.
    private static func agentCost(_ entry: ProjectAccumulator, agent: UsageAgent) -> Double? {
        var cost = 0.0, priced = 0
        for (modelKey, accumulator) in entry.models where modelKey.hasPrefix(agent.rawValue + "\u{1f}") {
            let model = String(modelKey.split(separator: "\u{1f}", maxSplits: 1, omittingEmptySubsequences: false)[1])
            if let estimate = totals(model, accumulator, agent: agent).estimatedCost, UsagePricing.price(for: model) != nil {
                cost += estimate
                priced += accumulator.counts[0...4].reduce(0, +)
            }
        }
        return priced > 0 ? rounded(cost) : nil
    }

    private static func totals(_ model: String, _ accumulator: Accumulator, agent: UsageAgent) -> UsageTotals {
        let c = accumulator.counts
        var totals = UsageTotals(model: model, sessions: accumulator.sessions.count, requests: c[5], turns: accumulator.turns,
                                 activeSeconds: accumulator.activeSeconds, inputTokens: c[0], outputTokens: c[1],
                                 cacheReadTokens: c[2], cacheWriteTokens: c[3] + c[4])
        if agent == .cursor {
            totals.estimatedCost = nil
        } else if let price = UsagePricing.price(for: model) {
            totals.estimatedCost = rounded(listCost(c, price) / 1_000_000)
        } else {
            totals.unpricedTokens = totals.totalTokens
            totals.estimatedCost = totals.totalTokens > 0 ? nil : 0
        }
        return totals
    }

    /// Input, output, cache read, and both cache writes at `price` (per million tokens), summed in steps
    /// so every Swift compiler can type-check it quickly. The fast-mode part costs `fast` times as much.
    private static func listCost(_ c: Bucket, _ price: ModelPrice) -> Double {
        standardCost(c[0...4], price) + standardCost(c[6...10], price) * ((price.fast ?? 1) - 1)
    }
    private static func standardCost(_ tokens: ArraySlice<Int>, _ price: ModelPrice) -> Double {
        let c = Array(tokens)
        var cost = Double(c[0]) * price.input
        cost += Double(c[1]) * price.output
        cost += Double(c[2]) * price.cacheRead
        cost += Double(c[3]) * price.cacheWrite5m
        cost += Double(c[4]) * price.cacheWrite1h
        return cost
    }

    private static func rounded(_ value: Double) -> Double { (value * 1_000_000).rounded() / 1_000_000 }

    // MARK: Dates

    // ISO8601DateFormatter is mutable. Reuse a pair on each parsing thread.
    private final class LogDateFormatters {
        let fractional = ISO8601DateFormatter()
        let wholeSeconds = ISO8601DateFormatter()

        init() { fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds] }
    }

    // Only handle canonical UTC log timestamps in 2000...2099. Within this
    // century every fourth year is a leap year, including 2000.
    private static func utcLogDate(_ bytes: UnsafeBufferPointer<UInt8>) -> Date? {
        guard bytes.count == 20 || bytes.count == 24,
              bytes[0] == 50, bytes[1] == 48, // 20
              bytes[4] == 45, bytes[7] == 45, bytes[10] == 84, // - - T
              bytes[13] == 58, bytes[16] == 58, bytes.last == 90 else { return nil } // : : Z

        func pair(_ index: Int) -> Int? {
            let a = bytes[index] &- 48
            let b = bytes[index + 1] &- 48
            guard a < 10, b < 10 else { return nil }
            return Int(a) * 10 + Int(b)
        }
        guard let year = pair(2), let month = pair(5), (1...12).contains(month),
              let day = pair(8), day > 0,
              let hour = pair(11), hour < 24,
              let minute = pair(14), minute < 60,
              let second = pair(17), second < 60 else { return nil }

        var milliseconds = 0
        if bytes.count == 24 {
            guard bytes[19] == 46, let prefix = pair(20), (48...57).contains(bytes[22]) else { return nil }
            milliseconds = prefix * 10 + Int(bytes[22] - 48)
        }

        let starts = year % 4 == 0
            ? [0, 31, 60, 91, 121, 152, 182, 213, 244, 274, 305, 335, 366]
            : [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334, 365]
        let dayOfYear = starts[month - 1] + day - 1
        guard dayOfYear < starts[month] else { return nil }
        let daysSince2000 = year * 365 + (year + 3) / 4 + dayOfYear
        let seconds = 946_684_800 + daysSince2000 * 86_400 + hour * 3600 + minute * 60 + second
        // Match Foundation's rounding before conversion to the Date reference epoch.
        return Date(timeIntervalSince1970: Double(seconds * 1000 + milliseconds) / 1000)
    }

    static func parseDate(_ text: String) -> Date? {
        if let date = text.utf8.withContiguousStorageIfAvailable(utcLogDate) ?? nil { return date }

        let key = "com.connorbescos.barista.logDateFormatters"
        let local = Thread.current.threadDictionary
        let formats: LogDateFormatters
        if let existing = local[key] as? LogDateFormatters {
            formats = existing
        } else {
            formats = LogDateFormatters()
            local[key] = formats
        }
        return formats.fractional.date(from: text) ?? formats.wholeSeconds.date(from: text)
    }
    static func formatDate(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
}

// MARK: - Output

public extension UsageReport {
    /// The JSON object described in docs/USAGE.md.
    var jsonObject: [String: Any] {
        func totals(_ t: UsageTotals) -> [String: Any] {
            ["sessions": t.sessions, "requests": t.requests, "turns": t.turns, "activeSeconds": t.activeSeconds,
             "inputTokens": t.inputTokens, "outputTokens": t.outputTokens, "cacheReadTokens": t.cacheReadTokens,
             "cacheWriteTokens": t.cacheWriteTokens, "totalTokens": t.totalTokens, "unpricedTokens": t.unpricedTokens,
             "estimatedCost": t.estimatedCost.map { $0 as Any } ?? NSNull()]
        }
        func window(_ w: LimitWindow) -> [String: Any] {
            var object: [String: Any] = ["id": w.id, "label": w.label, "windowMinutes": w.windowMinutes.map { $0 as Any } ?? NSNull(),
                                         "usedPercent": w.usedPercent, "resetsAt": w.resetsAt.map { UsageStore.formatDate($0) as Any } ?? NSNull(),
                                         "reset": w.reset,
                                         "elapsedPercent": w.elapsedPercent.map { $0 as Any } ?? NSNull(),
                                         "projectedPercent": w.projectedPercent.map { $0 as Any } ?? NSNull(),
                                         "limitAt": w.limitAt.map { UsageStore.formatDate($0) as Any } ?? NSNull(),
                                         "pace": w.pace.map { $0 as Any } ?? NSNull()]
            if let usd = w.usedUSD { object["usedUSD"] = usd }
            if let usd = w.limitUSD { object["limitUSD"] = usd }
            if let period = w.period { object["period"] = period }
            return object
        }
        return [
            "limits": limits.map { plan -> [String: Any] in
                ["agent": plan.agent.rawValue, "name": plan.name, "available": plan.available,
                 "source": plan.source.map { $0 as Any } ?? NSNull(),
                 "observedAt": plan.observedAt.map { UsageStore.formatDate($0) as Any } ?? NSNull(),
                 "plan": plan.plan.map { $0 as Any } ?? NSNull(),
                 "credits": plan.credits.map { ["balance": $0.balance.map { $0 as Any } ?? NSNull(), "unlimited": $0.unlimited] as Any } ?? NSNull(),
                 "windows": plan.windows.map(window)]
            },
            "estimateNote": Self.estimateNote,
            "generatedAt": UsageStore.formatDate(generatedAt),
            "periods": periods.map { period -> [String: Any] in
                [
                    "id": period.period.rawValue, "label": period.period.label,
                    "start": period.start.map { UsageStore.formatDate($0) as Any } ?? NSNull(),
                    "totalTokens": period.totalTokens, "estimatedCost": (period.estimatedCost * 1_000_000).rounded() / 1_000_000,
                    "activeSeconds": period.activeSeconds,
                    "projects": period.projects.map { project -> [String: Any] in
                        var object = totals(project.totals)
                        object["project"] = project.project.map { $0 as Any } ?? NSNull()
                        object["name"] = project.name
                        object["agents"] = project.agents.map { agent -> [String: Any] in
                            var entry = totals(agent.totals)
                            entry["agent"] = agent.agent.rawValue
                            entry["name"] = agent.agent.displayName
                            return entry
                        }
                        object["models"] = project.models.map { model -> [String: Any] in
                            var entry = totals(model.totals)
                            entry["agent"] = model.agent.rawValue
                            entry["model"] = model.totals.model
                            return entry
                        }
                        object["days"] = project.days.map { day -> [String: Any] in
                            ["date": day.date, "activeSeconds": day.activeSeconds, "totalTokens": day.totalTokens, "estimatedCost": day.estimatedCost]
                        }
                        return object
                    },
                    "agents": period.agents.map { agent -> [String: Any] in
                        var object = totals(agent.totals)
                        object["agent"] = agent.agent.rawValue
                        object["name"] = agent.agent.displayName
                        object["models"] = agent.models.map { model -> [String: Any] in
                            var entry = totals(model)
                            entry["model"] = model.model
                            return entry
                        }
                        return object
                    }
                ]
            }
        ]
    }

    func json() -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: jsonObject, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The `barista usage` text. Per-model lines appear when `detailed`.
    func text(detailed: Bool) -> String {
        var lines = ["Limits"]
        for plan in limits {
            lines.append("  " + plan.name.padding(toLength: 14, withPad: " ", startingAt: 0) + Self.limitSummary(plan, now: generatedAt))
        }
        lines += ["", "Usage from local logs · costs are API-price estimates, not your subscription bill"]
        let dateFormat = Date.FormatStyle().weekday(.abbreviated).month(.abbreviated).day()
        for period in periods {
            lines.append("")
            switch period.period {
            case .week, .month: lines.append("\(period.period.label) (since \(period.start.map { $0.formatted(dateFormat) } ?? ""))")
            default: lines.append(period.period.label)
            }
            for agent in period.agents {
                lines.append("  " + Self.summary(agent.agent.displayName.padding(toLength: 12, withPad: " ", startingAt: 0), agent.totals, agent: agent.agent))
                if detailed {
                    let width = agent.models.map(\.model.count).max() ?? 0
                    for model in agent.models {
                        let name = model.model.padding(toLength: width, withPad: " ", startingAt: 0)
                        lines.append("      " + Self.summary(name, model, agent: agent.agent, sessions: false))
                    }
                }
            }
            if detailed { lines += Self.projectLines(period.projects) }
        }
        return lines.joined(separator: "\n")
    }

    /// The Projects block: "  app           19m active · 2 sessions · 6.7K tokens · ~$0.02".
    static func projectLines(_ projects: [ProjectUsage]) -> [String] {
        var lines = ["", "Projects"]
        guard !projects.isEmpty else { return lines + ["  —"] }
        let shown = projects.prefix(10)
        let width = min(24, shown.map(\.name.count).max() ?? 0)
        let count = { (n: Int, word: String) in "\(n) \(word)\(n == 1 ? "" : "s")" }
        for project in shown {
            let t = project.totals
            let name = project.name.count > width ? String(project.name.prefix(width - 1)) + "…" : project.name.padding(toLength: width, withPad: " ", startingAt: 0)
            var parts = ["\(formatDuration(t.activeSeconds)) active", count(t.sessions, "session")]
            if t.turns > 0 { parts.append(count(t.turns, "turn")) }
            if t.totalTokens > 0 { parts += ["\(formatTokens(t.totalTokens)) tokens", formatCost(t.estimatedCost)] }
            lines.append("  \(name)  " + parts.joined(separator: " · "))
        }
        if projects.count > shown.count { lines.append("  … and \(projects.count - shown.count) more") }
        return lines
    }

    static func summary(_ name: String, _ t: UsageTotals, agent: UsageAgent, sessions: Bool = true) -> String {
        let count = { (n: Int, word: String) in "\(n) \(word)\(n == 1 ? "" : "s")" }
        if agent == .cursor {
            guard t.turns > 0 || t.sessions > 0 else { return "\(name)  —" }
            let parts = (sessions ? [count(t.sessions, "session")] : []) + [count(t.turns, "turn"), "\(formatDuration(t.activeSeconds)) active"]
            return "\(name)  " + parts.joined(separator: " · ")
        }
        guard t.totalTokens > 0 else { return "\(name)  —" }
        let parts = (sessions ? [count(t.sessions, "session")] : []) + ["\(formatTokens(t.totalTokens)) tokens", formatCost(t.estimatedCost)]
        return "\(name)  " + parts.joined(separator: " · ")
    }

    /// "5-hour 24% (resets 3:10 PM · on pace for 48%) · Weekly 0% (reset) · plan prolite · as of 2 hr ago".
    static func limitSummary(_ plan: PlanLimits, now: Date) -> String {
        guard plan.available else {
            switch plan.agent {
            case .claude: return "no data yet (open Barista and allow it to read your Claude account, or run barista limits refresh)"
            case .codex: return "no data yet (appears after your next Codex turn)"
            case .cursor: return "not available on this computer"
            }
        }
        var parts = plan.windows.map { window -> String in
            var percent = "\(window.label) \(Int(window.usedPercent.rounded()))%"
            if let used = window.usedUSD, let limit = window.limitUSD {
                percent += String(format: " ($%.2f of $%.2f)", used, limit)
            }
            if window.reset { return percent + " (reset)" }
            guard let resets = window.resetsAt else { return percent }
            var detail = "resets \(formatReset(resets, now: now))"
            if let limitAt = window.limitAt {
                detail += " · runs out \(formatReset(limitAt, now: now))"
            } else if let projected = window.projectedPercent {
                detail += " · on pace for \(Int(projected.rounded()))%"
            }
            return percent + " (\(detail))"
        }
        if let plan = plan.plan { parts.append("plan \(plan)") }
        if let credits = plan.credits, !credits.unlimited, let balance = credits.balance, let value = Double(balance) {
            parts.append("\(Int(value)) credits")
        }
        if let observed = plan.observedAt, now.timeIntervalSince(observed) > 600 {
            parts.append("as of \(RelativeDateTimeFormatter().localizedString(for: observed, relativeTo: now))")
        }
        return parts.joined(separator: " · ")
    }
    /// A time today or tomorrow ("3:10 PM"), else a date ("Nov 4").
    static func formatReset(_ date: Date, now: Date = Date()) -> String {
        date.timeIntervalSince(now) < 86400
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func formatTokens(_ value: Int) -> String {
        let n = Double(value)
        switch value {
        case ..<1000: return "\(value)"
        case ..<1_000_000: return String(format: "%.1fK", n / 1e3)
        case ..<1_000_000_000: return String(format: "%.1fM", n / 1e6)
        default: return String(format: "%.1fB", n / 1e9)
        }
    }
    static func formatCost(_ cost: Double?) -> String {
        guard let cost else { return "no price" }
        if cost > 0 && cost < 0.01 { return "<$0.01" }
        return String(format: "~$%.2f", cost)
    }
    static func formatDuration(_ seconds: Int) -> String {
        seconds >= 3600 ? "\(seconds / 3600)h \(seconds % 3600 / 60)m" : "\(max(0, seconds) / 60)m"
    }
}

/// Last week's totals, for the Monday summary (docs/USAGE.md, "Weekly summary").
public struct WeeklySummary: Sendable, Equatable {
    /// Monday 00:00 of the week summarized.
    public let weekStart: Date
    public let activeSeconds: Int
    public let projects: Int
    public let estimatedCost: Double
    /// "Last week: 14h 5m across 5 projects, about $38 at API prices." (cents under $10).
    public var text: String {
        let time = UsageReport.formatDuration(activeSeconds)
        let where_ = projects == 1 ? "in 1 project" : "across \(projects) projects"
        let cost = estimatedCost >= 10 ? String(format: ", about $%.0f at API prices", estimatedCost.rounded())
            : estimatedCost >= 0.01 ? String(format: ", about $%.2f at API prices", estimatedCost) : ""
        return "Last week: \(time) \(where_)\(cost)."
    }
}

public extension UsageReport {
    /// Active seconds for each of the last `days` days, oldest first, ending today. Needs the all-time period.
    func dailyActiveSeconds(days: Int, now: Date = Date(), calendar: Calendar = .current) -> [(date: Date, seconds: Int)]? {
        guard let all = periods.first(where: { $0.period == .all }) else { return nil }
        let keys = Self.dayKeys(calendar: calendar)
        var totals: [String: Int] = [:]
        if let index {
            var query = UsageQuery(range: .custom)
            query.from = calendar.date(byAdding: .day, value: 1 - days, to: now) ?? now
            query.through = now
            for (date, day) in index.select(query, now: now, calendar: calendar).days {
                totals[keys.string(from: date)] = day.seconds
            }
        } else {
            for project in all.projects { for day in project.days { totals[day.date, default: 0] += day.activeSeconds } }
        }
        let today = calendar.startOfDay(for: now)
        return (0..<days).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today).map { ($0, totals[keys.string(from: $0)] ?? 0) }
        }
    }

    /// Monday-to-Sunday totals for the week before `now`'s week, or nil with no activity. Needs the all-time period.
    func lastWeekSummary(now: Date = Date(), calendar: Calendar = .current) -> WeeklySummary? {
        guard let all = periods.first(where: { $0.period == .all }),
              let thisWeek = UsagePeriod.week.start(now: now, calendar: calendar),
              let lastWeek = calendar.date(byAdding: .day, value: -7, to: thisWeek) else { return nil }
        let keys = Self.dayKeys(calendar: calendar)
        let dates = Set((0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: lastWeek).map(keys.string(from:)) })
        var seconds = 0, cost = 0.0, projects = 0
        for project in all.projects {
            let days = project.days.filter { dates.contains($0.date) }
            let active = days.reduce(0) { $0 + $1.activeSeconds }
            if active > 0 || days.contains(where: { $0.totalTokens > 0 }) { projects += 1 }
            seconds += active
            cost += days.reduce(0) { $0 + $1.estimatedCost }
        }
        if let index {
            var query = UsageQuery(range: .custom)
            query.from = lastWeek
            query.through = thisWeek.addingTimeInterval(-1)
            seconds = index.select(query, now: now, calendar: calendar).total.seconds
        }
        guard seconds >= 60 else { return nil }
        return WeeklySummary(weekStart: lastWeek, activeSeconds: seconds, projects: projects, estimatedCost: cost)
    }

    private static func dayKeys(calendar: Calendar) -> DateFormatter {
        let format = DateFormatter()
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        return format
    }
}
