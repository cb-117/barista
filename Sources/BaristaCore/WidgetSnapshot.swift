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

    public let generatedAt: Date
    public let awake: Bool
    /// Your own timer (the panel's Keep awake), if one is running.
    public let timer: Timer?
    /// Everything else keeping the Mac awake: agents, commands, watched apps, scheduled hours.
    public let tasks: [Task]
    /// Plan limits that have data, at most two windows per plan.
    public let limits: [Limit]

    public static let fileName = "widget.json"

    public init(generatedAt: Date, awake: Bool, timer: Timer?, tasks: [Task], limits: [Limit]) {
        self.generatedAt = generatedAt; self.awake = awake; self.timer = timer; self.tasks = tasks; self.limits = limits
    }

    public static func make(sessions: [CoffeeLease], limits: [PlanLimits], now: Date) -> WidgetSnapshot {
        let manual = sessions.first { $0.source == .manual }
        let tasks = sessions.filter { $0.source != .manual }.map { lease in
            Task(id: lease.id, title: lease.title,
                 kind: lease.isScheduled ? .scheduled : lease.source == .agent ? .agent : lease.source == .command ? .command : .app,
                 endsAt: lease.expiresAt, progress: lease.progress)
        }
        let limitRows = limits.filter(\.available).flatMap { plan in
            plan.windows.prefix(2).map { window in
                Limit(agent: plan.agent.rawValue, name: plan.name, label: window.label, usedPercent: window.usedPercent,
                      resetsAt: window.resetsAt, pace: window.pace)
            }
        }
        return WidgetSnapshot(generatedAt: now, awake: !sessions.isEmpty,
                              timer: manual.map { Timer(endsAt: $0.expiresAt, indefinite: $0.expiresAt == nil) },
                              tasks: tasks, limits: limitRows)
    }

    /// Equal apart from when it was made.
    public func sameContent(as other: WidgetSnapshot) -> Bool {
        awake == other.awake && timer == other.timer && tasks == other.tasks && limits == other.limits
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
        if let current = load(), current.sameContent(as: snapshot) { return false }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try CoffeeJSON.encoder().encode(snapshot).write(to: url, options: .atomic)
        return true
    }
}
