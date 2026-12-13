import BaristaShared
import SwiftUI
import WidgetKit

private let coffee = Color(red: 0.78, green: 0.35, blue: 0.17)

@main
struct PhoneWidgetBundle: WidgetBundle {
    var body: some Widget { ComputerWidget() }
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
    let snapshot: WidgetSnapshot
    let sample: Bool
}

struct Provider: TimelineProvider {
    /// The phone app saves the selected computer's last status here after each refresh.
    private var stored: WidgetSnapshot? {
        WidgetStore.shared(appGroup: Bundle.main.object(forInfoDictionaryKey: "BaristaAppGroup") as? String)?.load()
    }
    func placeholder(in context: Context) -> Entry { Entry(date: .now, snapshot: .sample, sample: true) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, snapshot: stored ?? .sample, sample: stored == nil))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let snapshot = stored ?? .sample
        let next = snapshot.timer?.endsAt.map { max($0, .now.addingTimeInterval(60)) } ?? .now.addingTimeInterval(15 * 60)
        completion(Timeline(entries: [Entry(date: .now, snapshot: snapshot, sample: stored == nil)], policy: .after(next)))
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
        let snapshot = entry.snapshot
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
                Text("☕ Awake · \(end, style: .timer)")
            } else {
                Text(snapshot.awake ? "☕ Awake" : "☕ Resting")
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
            if entry.sample { Text("Sample").font(.caption2).foregroundStyle(.secondary) }
        }
    }
    private func progress(_ snapshot: WidgetSnapshot) -> Double {
        guard let end = snapshot.timer?.endsAt else { return snapshot.awake ? 1 : 0 }
        return min(1, max(0, end.timeIntervalSinceNow / 3600))
    }
}
