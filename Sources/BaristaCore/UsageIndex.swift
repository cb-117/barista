import Foundation

/// Calendar ranges for the UI. Keep CLI and RPC period identifiers stable.
public enum UsageRange: String, CaseIterable, Sendable {
    case today, yesterday, week, month, seven, thirty, ninety, all, custom
    public var title: String {
        switch self {
        case .today: "Today"
        case .yesterday: "Yesterday"
        case .week: "This week"
        case .month: "This month"
        case .seven: "Last 7 days"
        case .thirty: "Last 30 days"
        case .ninety: "Last 90 days"
        case .all: "All time"
        case .custom: "Custom"
        }
    }
}

public struct UsageQuery: Equatable, Sendable {
    public var range: UsageRange
    public var from = Date()
    public var through = Date()
    public var agent: UsageAgent?
    public var project: String?
    public var model: String?
    public init(range: UsageRange = .week) { self.range = range }

    public func dates(now: Date, calendar: Calendar) -> (start: Date?, end: Date) {
        let today = calendar.startOfDay(for: now)
        func offset(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: today) ?? today }
        switch range {
        case .today: return (today, now)
        case .yesterday: return (offset(-1), today)
        case .week: return (UsagePeriod.week.start(now: now, calendar: calendar), now)
        case .month: return (UsagePeriod.month.start(now: now, calendar: calendar), now)
        case .seven: return (offset(-6), now)
        case .thirty: return (offset(-29), now)
        case .ninety: return (offset(-89), now)
        case .all: return (nil, now)
        case .custom:
            let end = calendar.startOfDay(for: max(from, through))
            return (calendar.startOfDay(for: min(from, through)), min(now, calendar.date(byAdding: .day, value: 1, to: end) ?? now))
        }
    }

    public func previous(now: Date, calendar: Calendar = .current) -> UsageQuery? {
        let dates = dates(now: now, calendar: calendar)
        guard let start = dates.start, dates.end > start,
              let last = calendar.date(byAdding: .day, value: -1, to: start) else { return nil }
        let days = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: dates.end.addingTimeInterval(-0.001))).day ?? 0
        var result = self
        result.range = .custom
        result.from = calendar.date(byAdding: .day, value: -days, to: last) ?? last
        result.through = last
        return result
    }
}

public struct UsageSummary: Sendable, Equatable {
    public internal(set) var seconds = 0
    public internal(set) var tokens = 0
    public internal(set) var unpriced = 0
    public internal(set) var cost: Double?
    public internal(set) var reads = 0
    public internal(set) var input = 0
    public internal(set) var output = 0
    public internal(set) var writes = 0
    /// Requests for Claude and Codex, turns for Cursor.
    public internal(set) var turns = 0
    private var sessionIDs: Set<String> = []
    public var sessions: Int { sessionIDs.count }
    public var cacheShare: Double? { reads + input > 0 ? Double(reads) / Double(reads + input) : nil }

    mutating func record(_ event: UsageIndex.Event) {
        tokens += event.tokens
        reads += event.reads
        input += event.input
        output += event.output
        writes += event.writes
        turns += event.turns
        if let price = event.cost { cost = (cost ?? 0) + price }
        else { unpriced += event.tokens }
        sessionIDs.insert(event.agent.rawValue + ":" + event.session)
    }
}

public struct UsageSelection: Sendable {
    public internal(set) var total = UsageSummary()
    public internal(set) var days = [Date: UsageSummary]()
    public internal(set) var hours = [Date: UsageSummary]()
    public internal(set) var agents = [UsageAgent: UsageSummary]()
    public internal(set) var dailyAgents = [UsageAgent: [Date: UsageSummary]]()
    public internal(set) var projects = [String: UsageSummary]()
    public internal(set) var models = [String: UsageSummary]()
    public let query: UsageQuery
    public let start: Date?
    public let end: Date
    public var measuresTime: Bool { query.model == nil }
    public static func projectLabel(_ id: String) -> String {
        id.isEmpty ? "Unknown" : (id as NSString).lastPathComponent
    }
}

/// In-memory detail for native analytics. Never serialized into a report.
/// Recorded runs have no model identity. Model filters therefore omit elapsed time.
public struct UsageIndex: Sendable, Equatable {
    struct Event: Equatable, Sendable {
        let agent: UsageAgent
        let project, model, session: String
        let date: Date
        let tokens, reads, input: Int
        let cost: Double?
        var output = 0
        var writes = 0
        var turns = 0
    }
    struct Run: Equatable, Sendable {
        let agent: UsageAgent
        let project: String
        let start, end: Int
    }
    var events: [Event] = []
    var runs: [Run] = []
    /// Every model with recorded activity, including turns still under way.
    public var models: [String] { Set(events.map(\.model)).sorted() }

    public func select(_ query: UsageQuery, now: Date, calendar: Calendar = .current) -> UsageSelection {
        let (start, end) = query.dates(now: now, calendar: calendar)
        var selection = UsageSelection(query: query, start: start, end: end)
        func matches(_ agent: UsageAgent, _ project: String) -> Bool {
            (query.agent == nil || query.agent == agent) && (query.project == nil || query.project == project)
        }
        let byHour = start.map { end.timeIntervalSince($0) <= 32 * 86400 } ?? false
        let includesNow = query.range != .yesterday && (query.range != .custom
            || max(query.from, query.through) >= calendar.startOfDay(for: now))
        for event in events where matches(event.agent, event.project) && (query.model == nil || query.model == event.model) {
            guard event.date >= (start ?? .distantPast),
                  event.date < end || (includesNow && event.date == now) else { continue }
            let day = calendar.startOfDay(for: event.date)
            selection.days[day, default: UsageSummary()].record(event)
            selection.dailyAgents[event.agent, default: [:]][day, default: UsageSummary()].record(event)
            if byHour, let hour = calendar.dateInterval(of: .hour, for: event.date)?.start {
                selection.hours[hour, default: UsageSummary()].record(event)
            }
            selection.agents[event.agent, default: UsageSummary()].record(event)
            selection.projects[event.project, default: UsageSummary()].record(event)
            selection.models[event.model, default: UsageSummary()].record(event)
            selection.total.record(event)
        }
        guard selection.measuresTime else { return selection }
        let filtered = runs.filter { matches($0.agent, $0.project) }
        let lower = start.map { Int($0.timeIntervalSince1970) } ?? Int.min
        let upper = Int(end.timeIntervalSince1970)
        func clipped(_ runs: [Run]) -> [(Int, Int)] {
            UsageStore.joined(runs.map { ($0.start, $0.end) }).compactMap {
                let l = max(lower, $0.0), r = min(upper, $0.1)
                return r > l ? (l, r) : nil
            }
        }
        for (id, runs) in Dictionary(grouping: filtered, by: \.project) {
            for (a, b) in clipped(runs) { selection.projects[id, default: UsageSummary()].seconds += b - a }
        }
        for (agent, runs) in Dictionary(grouping: filtered, by: \.agent) {
            for (a, b) in clipped(runs) { selection.agents[agent, default: UsageSummary()].seconds += b - a }
        }
        for (a, b) in clipped(filtered) {
            selection.total.seconds += b - a
            var cursor = a
            while cursor < b {
                let date = Date(timeIntervalSince1970: Double(cursor))
                guard let interval = calendar.dateInterval(of: byHour ? .hour : .day, for: date) else { break }
                let stop = min(b, Int(interval.end.timeIntervalSince1970))
                guard stop > cursor else { break }
                selection.days[calendar.startOfDay(for: date), default: UsageSummary()].seconds += stop - cursor
                if byHour { selection.hours[interval.start, default: UsageSummary()].seconds += stop - cursor }
                cursor = stop
            }
        }
        return selection
    }
}
