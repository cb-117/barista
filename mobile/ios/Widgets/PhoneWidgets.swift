import ActivityKit
import BaristaShared
import SwiftUI
import WidgetKit

private let coffee = Color(red: 0.78, green: 0.35, blue: 0.17)

@main
struct PhoneWidgetBundle: WidgetBundle {
    var body: some Widget {
        ComputerWidget()
        AwakeActivity()
    }
}

/// Home Screen and Lock Screen: your computer awake or resting, the countdown, and the busiest limit.
struct ComputerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BaristaComputer", provider: Provider()) { entry in
            ComputerWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Barista")
        .description("Whether your computer is awake, your timer, and your limits.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct Entry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

struct Provider: TimelineProvider {
    /// The phone app saves the selected computer's last status here after each refresh.
    private var stored: WidgetSnapshot? {
        WidgetStore.shared(appGroup: Bundle.main.object(forInfoDictionaryKey: "BaristaAppGroup") as? String)?.load()
    }
    func placeholder(in context: Context) -> Entry { Entry(date: .now, snapshot: .sample) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, snapshot: context.isPreview ? .sample : current))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let now = Date()
        guard let snapshot = current else {
            completion(Timeline(entries: [Entry(date: now, snapshot: nil)], policy: .after(now.addingTimeInterval(900))))
            return
        }
        let stale = snapshot.generatedAt.addingTimeInterval(120)
        let end = min(snapshot.timer?.endsAt ?? stale, stale)
        completion(Timeline(entries: [Entry(date: now, snapshot: snapshot), Entry(date: end, snapshot: nil)], policy: .after(end)))
    }

    private var current: WidgetSnapshot? {
        guard let value = stored, abs(value.generatedAt.timeIntervalSinceNow) < 120,
              value.timer?.endsAt.map({ $0 > Date() }) ?? true else { return nil }
        return value
    }
}

extension WidgetSnapshot {
    static var sample: WidgetSnapshot {
        WidgetSnapshot(generatedAt: .now, awake: true, timer: .init(endsAt: .now.addingTimeInterval(47 * 60), indefinite: false),
                       tasks: [.init(id: "a", title: "Claude Code", kind: .agent, endsAt: nil, progress: nil)],
                       limits: [.init(agent: "claude", name: "Claude", label: "Weekly", usedPercent: 71, resetsAt: .now.addingTimeInterval(86400 * 2), pace: "over")],
                       today: .init(tokens: 480_000_000, cost: 140, activeSeconds: 7500))
    }
}

struct ComputerWidgetView: View {
    let entry: Entry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let snapshot = entry.snapshot {
            content(snapshot).privacySensitive()
        } else {
            Label("Refresh in Barista", systemImage: "arrow.clockwise")
        }
    }

    @ViewBuilder
    private func content(_ snapshot: WidgetSnapshot) -> some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: progress(snapshot)) {
                Image(systemName: "cup.and.saucer.fill")
            } currentValueLabel: {
                if let end = snapshot.timer?.endsAt { Text(end, style: .timer).monospacedDigit() } else { Image(systemName: snapshot.awake ? "cup.and.saucer.fill" : "moon.zzz") }
            }
            .gaugeStyle(.accessoryCircularCapacity)
        case .accessoryInline:
            if let end = snapshot.timer?.endsAt {
                Text("Awake · \(end, style: .timer)")
            } else {
                Text(snapshot.awake ? "Awake" : "Resting")
            }
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Label(snapshot.awake ? "Awake" : "Resting", systemImage: "cup.and.saucer.fill").font(.headline)
                if let end = snapshot.timer?.endsAt { Text(end, style: .timer).monospacedDigit() }
                if let limit = snapshot.limits.max(by: { $0.usedPercent < $1.usedPercent }) {
                    Text("\(limit.name) \(limit.label) \(Int(limit.usedPercent))%").font(.caption)
                }
            }
        case .systemMedium:
            HStack(spacing: 16) {
                status(snapshot)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(snapshot.limits.prefix(3)) { limit in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("\(limit.name) · \(limit.label)").font(.caption)
                                Spacer()
                                Text("\(Int(limit.usedPercent))%").font(.caption.weight(.semibold))
                            }
                            ProgressView(value: min(limit.usedPercent, 100), total: 100).tint(limit.pace == "over" ? .orange : coffee)
                        }
                    }
                    if snapshot.limits.isEmpty { Text("No limits yet").font(.caption).foregroundStyle(.secondary) }
                    if let today = snapshot.today {
                        Text("Today \(today.tokens.formatted(.number.notation(.compactName))) tokens · \(today.cost.formatted(.currency(code: "USD").precision(.fractionLength(0))))")
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
            }
        default:
            status(snapshot)
        }
    }

    private func status(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: snapshot.awake ? "cup.and.saucer.fill" : "cup.and.saucer").foregroundStyle(coffee)
                Text(snapshot.awake ? "Awake" : "Resting").font(.headline)
            }
            Spacer(minLength: 0)
            if let end = snapshot.timer?.endsAt {
                Text(end, style: .timer).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
            } else if snapshot.timer?.indefinite == true {
                Text("∞").font(.system(size: 34, weight: .semibold, design: .rounded))
            } else {
                Text("\(snapshot.tasks.count) tasks").font(.title3.weight(.semibold))
            }
        }
    }
    private func progress(_ snapshot: WidgetSnapshot) -> Double {
        guard let end = snapshot.timer?.endsAt else { return snapshot.awake ? 1 : 0 }
        return min(1, max(0, end.timeIntervalSinceNow / 3600))
    }
}

struct AwakeActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimerActivity.self) { context in
            HStack {
                Label("Barista", systemImage: "cup.and.saucer.fill").foregroundStyle(coffee)
                Spacer()
                details(context)
            }
            .padding().privacySensitive()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Barista", systemImage: "cup.and.saucer.fill").foregroundStyle(coffee)
                }
                DynamicIslandExpandedRegion(.trailing) { details(context) }
            } compactLeading: {
                Image(systemName: "cup.and.saucer.fill").foregroundStyle(coffee)
            } compactTrailing: {
                if context.isStale { Image(systemName: "arrow.clockwise") }
                else if let end = context.state.endsAt {
                    Text(end, style: .timer).monospacedDigit().frame(maxWidth: 62)
                } else { Text("\(context.state.tasks)") }
            } minimal: {
                Image(systemName: context.isStale ? "arrow.clockwise" : "cup.and.saucer.fill")
            }
        }
    }

    @ViewBuilder
    private func details(_ context: ActivityViewContext<TimerActivity>) -> some View {
        if context.isStale { Text("Refresh in Barista") }
        else if let end = context.state.endsAt { Text(end, style: .timer).monospacedDigit() }
        else if context.state.tasks > 0 { Text("\(context.state.tasks) tasks") }
        else { Text("Until stopped") }
    }
}
