import Foundation

/// What Barista's widgets show. The app writes it to a folder the widget extension can read
/// (an App Group container); the widget never talks to the app or touches power assertions.
public struct WidgetSnapshot: Codable, Sendable, Equatable {
    public struct Timer: Codable, Sendable, Equatable {
        public let endsAt: Date?
        public let indefinite: Bool
        public init(endsAt: Date?, indefinite: Bool) { self.endsAt = endsAt; self.indefinite = indefinite }
    }

    public enum TaskKind: String, Codable, Sendable {
        case agent, command, app, scheduled
    }

    public struct Task: Codable, Sendable, Equatable, Identifiable {
        public let id: String
        public let title: String
        public let kind: TaskKind
        public let endsAt: Date?
        public let progress: Double?
        public init(id: String, title: String, kind: TaskKind, endsAt: Date?, progress: Double?) {
            self.id = id; self.title = title; self.kind = kind; self.endsAt = endsAt; self.progress = progress
        }
    }

    public struct Limit: Codable, Sendable, Equatable, Identifiable {
        public var id: String { "\(agent)-\(label)" }
        public let agent: String
        public let name: String
        public let label: String
        public let usedPercent: Double
        public let resetsAt: Date?
        /// "over" when on course to run out before the reset.
        public let pace: String?
        public init(agent: String, name: String, label: String, usedPercent: Double, resetsAt: Date?, pace: String?) {
            self.agent = agent; self.name = name; self.label = label; self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.pace = pace
        }
    }

    /// Today's work across agents, for the widgets' stats.
    public struct Today: Codable, Sendable, Equatable {
        public let tokens: Int
        public let cost: Double
        public let activeSeconds: Int
        public init(tokens: Int, cost: Double, activeSeconds: Int) { self.tokens = tokens; self.cost = cost; self.activeSeconds = activeSeconds }
    }

    /// Totals only. No project or session identifiers are needed for configurable usage widgets.
    public struct Summary: Codable, Sendable, Equatable {
        public let period: String
        public let agent: String
        public let tokens: Int?
        public let cost: Double?
        public let activeSeconds: Int
        public let expiresAt: Date

        public init(period: String, agent: String, tokens: Int?, cost: Double?, activeSeconds: Int, expiresAt: Date) {
            self.period = period; self.agent = agent; self.tokens = tokens; self.cost = cost
            self.activeSeconds = activeSeconds; self.expiresAt = expiresAt
        }
    }
    public var summaries: [Summary]?
    public var privacy: Bool?
    public let generatedAt: Date
    public let awake: Bool
    /// Your own timer (the panel's Keep awake), if one is running.
    public let timer: Timer?
    /// Everything else keeping the Mac awake: agents, commands, watched apps, scheduled hours.
    public let tasks: [Task]
    /// Plan limits that have data, at most two windows per plan.
    public let limits: [Limit]
    /// nil until usage has been read (and in snapshots written by older versions).
    public var today: Today? = nil

    public static let fileName = "widget.json"

    public init(generatedAt: Date, awake: Bool, timer: Timer?, tasks: [Task], limits: [Limit], today: Today? = nil) {
        self.generatedAt = generatedAt; self.awake = awake; self.timer = timer; self.tasks = tasks; self.limits = limits; self.today = today
    }

    /// Ignore expired holds even if the app is no longer running to rewrite the snapshot.
    public func current(at date: Date) -> Self {
        let liveTimer = timer.flatMap { $0.indefinite || ($0.endsAt ?? .distantPast) > date ? $0 : nil }
        let liveTasks = tasks.filter { ($0.endsAt ?? .distantFuture) > date }
        let liveLimits = limits.filter { ($0.resetsAt ?? .distantFuture) > date }
        var result = Self(generatedAt: generatedAt, awake: liveTimer != nil || !liveTasks.isEmpty,
                          timer: liveTimer, tasks: liveTasks, limits: liveLimits,
                          today: Calendar.current.isDate(generatedAt, inSameDayAs: date) ? today : nil)
        result.summaries = summaries?.filter { $0.expiresAt > date }
        result.privacy = privacy
        return result
    }

    /// Equal apart from when it was made.
    public func sameContent(as other: WidgetSnapshot) -> Bool {
        awake == other.awake && timer == other.timer && tasks == other.tasks && limits == other.limits && today == other.today
            && summaries == other.summaries && privacy == other.privacy
    }
}

/// Reads and writes the widget snapshot in one folder.
public struct WidgetStore: Sendable {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    /// The App Group container shared with the widget extension, if this build has one.
    public static func shared(appGroup: String?) -> WidgetStore? {
        guard let appGroup, !appGroup.isEmpty,
              let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        return WidgetStore(folder: url)
    }

    var url: URL { folder.appendingPathComponent(WidgetSnapshot.fileName) }

    public func load() -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? CoffeeJSON.decoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Writes the snapshot unless the file already says the same. Returns whether it wrote.
    @discardableResult
    public func save(_ snapshot: WidgetSnapshot) throws -> Bool {
        // Compare as saved: the file keeps whole seconds, so the original dates never match it.
        let data = try CoffeeJSON.encoder().encode(snapshot)
        let saved = try CoffeeJSON.decoder().decode(WidgetSnapshot.self, from: data)
        if let current = load(), current.sameContent(as: saved) { return false }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return true
    }
}
