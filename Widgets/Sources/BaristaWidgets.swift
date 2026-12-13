import AppIntents
import BaristaCore
import SwiftUI
import WidgetKit

@main
struct BaristaWidgetBundle: WidgetBundle {
    var body: some Widget {
        BaristaWidget()
        if #available(macOS 26.0, *) { KeepAwakeControl() }
    }
}

struct BaristaWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "BaristaStatus", intent: WidgetOptions.self, provider: SnapshotProvider()) { entry in
            BaristaWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Barista")
        .description("Choose a metric, agent and period alongside your timer and active tasks.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

enum FocusMetric: String, AppEnum {
    case status, tokens, cost, active
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Metric"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .status: "Timer and tasks", .tokens: "Tokens", .cost: "Estimated API cost", .active: "Active time"
    ]
}

enum FocusAgent: String, AppEnum {
    case all, claude, codex
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Agent"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .all: "All agents", .claude: "Claude Code", .codex: "Codex"
    ]
    var label: String {
        switch self { case .all: "All"; case .claude: "Claude"; case .codex: "Codex" }
    }
}

enum FocusPeriod: String, AppEnum {
    case today, week, month
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Period"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .today: "Today", .week: "This week", .month: "This month"
    ]
    var label: String { UsagePeriod(rawValue: rawValue)?.label ?? "" }
}

enum CoffeeAccent: String, AppEnum {
    case espresso, sage, system
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Appearance"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .espresso: "Espresso", .sage: "Sage", .system: "System accent"
    ]
}

struct WidgetOptions: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Barista"
    @Parameter(title: "Main number", default: .status) var metric: FocusMetric
    @Parameter(title: "Usage and limits", default: .all) var agent: FocusAgent
    @Parameter(title: "Usage period", default: .today) var period: FocusPeriod
    @Parameter(title: "Accent", default: .espresso) var accent: CoffeeAccent
    @Parameter(title: "Show task names", default: false) var names: Bool
}

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let options: WidgetOptions
}

struct SnapshotProvider: AppIntentTimelineProvider {
    private var store: WidgetStore? {
        WidgetStore.shared(appGroup: Bundle.main.object(forInfoDictionaryKey: "BaristaAppGroup") as? String)
    }

    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .preview, options: WidgetOptions())
    }

    func snapshot(for configuration: WidgetOptions, in context: Context) async -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: context.isPreview ? .preview : store?.load()?.current(at: .now), options: configuration)
    }

    func timeline(for configuration: WidgetOptions, in context: Context) async -> Timeline<SnapshotEntry> {
        let now = Date()
        let value = store?.load()?.current(at: now)
        // Queue expiration entries up front. The system may delay a requested reload.
        var dates: Set<Date> = [now]
        if let value {
            if let end = value.timer?.endsAt { dates.insert(end) }
            dates.formUnion(value.tasks.compactMap(\.endsAt))
            dates.formUnion(value.limits.compactMap(\.resetsAt))
            dates.formUnion(value.summaries?.map(\.expiresAt) ?? [])
        }
        let entries = dates.filter { $0 >= now }.sorted().map { date in
            SnapshotEntry(date: date, snapshot: value?.current(at: date), options: configuration)
        }
        let refresh = now.addingTimeInterval(1800)
        return Timeline(entries: entries, policy: .after(min(entries.dropFirst().first?.date ?? refresh, refresh)))
    }
}

extension WidgetSnapshot {
    static let preview: WidgetSnapshot = {
        let now = Date()
        return WidgetSnapshot(generatedAt: now, awake: true, timer: Timer(endsAt: now.addingTimeInterval(53 * 60), indefinite: false),
                              tasks: [Task(id: "a", title: "Claude Code", kind: .agent, endsAt: nil, progress: nil),
                                      Task(id: "c", title: "make test", kind: .command, endsAt: nil, progress: 0.6)],
                              limits: [Limit(agent: "claude", name: "Claude", label: "5-hour", usedPercent: 42, resetsAt: now.addingTimeInterval(7200), pace: "ok"),
                                       Limit(agent: "claude", name: "Claude", label: "Weekly", usedPercent: 71, resetsAt: now.addingTimeInterval(3 * 86400), pace: "over")],
                              today: Today(tokens: 480_000_000, cost: 140, activeSeconds: 7500))
    }()
}
