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
        StaticConfiguration(kind: "BaristaStatus", provider: SnapshotProvider()) { entry in
            BaristaWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Barista")
        .description("Whether your Mac is kept awake, what's keeping it awake, and your plan limits.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct SnapshotProvider: TimelineProvider {
    private var store: WidgetStore? {
        WidgetStore.shared(appGroup: Bundle.main.object(forInfoDictionaryKey: "BaristaAppGroup") as? String)
    }
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: Date(), snapshot: .preview) }
    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: Date(), snapshot: context.isPreview ? .preview : store?.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        // The app reloads timelines whenever the snapshot changes; the countdown text updates itself.
        // Refresh at the next end so a finished timer doesn't linger if the app is gone.
        let snapshot = store?.load()
        let now = Date()
        let ends = ([snapshot?.timer?.endsAt] + (snapshot?.tasks.map(\.endsAt) ?? [])).compactMap { $0 }.filter { $0 > now }
        let next = ends.min() ?? now.addingTimeInterval(30 * 60)
        completion(Timeline(entries: [SnapshotEntry(date: now, snapshot: snapshot)], policy: .after(next)))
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
