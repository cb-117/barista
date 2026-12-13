import AppIntents
import BaristaCore
import SwiftUI
import WidgetKit

/// Coffee brown, the app's accent.
private let coffee = Color(red: 0.55, green: 0.34, blue: 0.20)

struct BaristaWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let snapshot = entry.snapshot {
            switch family {
            case .systemSmall: SmallView(snapshot: snapshot)
            case .systemMedium: MediumView(snapshot: snapshot)
            default: LargeView(snapshot: snapshot)
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "cup.and.saucer").font(.title).foregroundStyle(coffee)
                Text("Open Barista to start").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .widgetURL(BaristaLink.panel.url)
        }
    }
}

// MARK: Pieces

private struct StatusHeader: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: snapshot.awake ? "cup.and.saucer.fill" : "cup.and.saucer")
                .foregroundStyle(snapshot.awake ? coffee : .secondary)
                .widgetAccentable()
            Text(snapshot.awake ? "Awake" : "Resting").font(.headline)
            Spacer(minLength: 0)
        }
    }
}

/// Time left on your own timer, counting down live, or ∞.
private struct TimerText: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        if let timer = snapshot.timer {
            if timer.indefinite {
                Text("∞").font(.system(size: 34, weight: .semibold, design: .rounded))
            } else if let end = timer.endsAt {
                Text(timerInterval: Date()...max(end, Date()), countsDown: true)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
        } else if !snapshot.tasks.isEmpty {
            Text("\(snapshot.tasks.count) \(snapshot.tasks.count == 1 ? "task" : "tasks")")
                .font(.system(size: 26, weight: .semibold, design: .rounded))
        } else {
            Text("Mac can sleep").font(.callout).foregroundStyle(.secondary)
        }
    }
}

private struct ActionButton: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        if snapshot.timer != nil {
            Button(intent: StopTimerIntent()) { Label("Stop", systemImage: "stop.fill") }
                .tint(.secondary)
        } else {
            Button(intent: KeepAwakeIntent(minutes: 60)) { Label("1 hour", systemImage: "cup.and.saucer.fill") }
                .tint(coffee)
        }
    }
}

private struct TaskRow: View {
    let task: WidgetSnapshot.Task
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 14)
            Text(task.title).lineLimit(1)
            Spacer(minLength: 4)
            if let progress = task.progress {
                Text(progress, format: .percent.precision(.fractionLength(0))).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .font(.caption)
    }
    private var symbol: String {
        switch task.kind {
        case .agent: "sparkles"
        case .command: "terminal"
        case .app: "app"
        case .scheduled: "calendar"
        }
    }
}

private struct LimitRow: View {
    let limit: WidgetSnapshot.Limit
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("\(limit.name) · \(limit.label)").lineLimit(1)
                Spacer()
                Text("\(Int(limit.usedPercent.rounded()))%").monospacedDigit()
                    .foregroundStyle(limit.pace == "over" ? .orange : .secondary)
            }
            .font(.caption)
            ProgressView(value: min(limit.usedPercent, 100), total: 100)
                .tint(limit.usedPercent >= 95 ? .red : limit.pace == "over" ? .orange : coffee)
        }
    }
}

/// Today's tokens, estimated cost, and active time.
private struct TodayStats: View {
    let today: WidgetSnapshot.Today
    var body: some View {
        HStack(spacing: 12) {
            stat(today.tokens.formatted(.number.notation(.compactName)), "tokens")
            stat(today.cost.formatted(.currency(code: "USD").precision(.fractionLength(0))), "est. cost")
            stat(Duration.seconds(today.activeSeconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: 1)), "active")
        }
    }
    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(.callout, design: .rounded).weight(.semibold)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// MARK: Families

private struct SmallView: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StatusHeader(snapshot: snapshot)
            Spacer(minLength: 0)
            TimerText(snapshot: snapshot)
            ActionButton(snapshot: snapshot).font(.caption).buttonStyle(.borderedProminent)
        }
        .widgetURL(BaristaLink.panel.url)
    }
}

private struct MediumView: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                StatusHeader(snapshot: snapshot)
                Spacer(minLength: 0)
                TimerText(snapshot: snapshot)
                ActionButton(snapshot: snapshot).font(.caption).buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                if snapshot.limits.isEmpty {
                    Text("Keeping awake").font(.caption2).foregroundStyle(.secondary).textCase(.uppercase)
                    if snapshot.tasks.isEmpty {
                        Text("No tasks").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(snapshot.tasks.prefix(3)) { TaskRow(task: $0) }
                    }
                } else {
                    Text("Limits").font(.caption2).foregroundStyle(.secondary).textCase(.uppercase)
                    ForEach(snapshot.limits.prefix(2)) { LimitRow(limit: $0) }
                }
                Spacer(minLength: 0)
                if let today = snapshot.today { TodayStats(today: today) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .widgetURL(BaristaLink.panel.url)
    }
}

private struct LargeView: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                StatusHeader(snapshot: snapshot)
                ActionButton(snapshot: snapshot).font(.caption).buttonStyle(.borderedProminent)
            }
            TimerText(snapshot: snapshot)
            Divider()
            Text("Keeping awake").font(.caption2).foregroundStyle(.secondary).textCase(.uppercase)
            if snapshot.tasks.isEmpty {
                Text("No tasks").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(snapshot.tasks.prefix(4)) { TaskRow(task: $0) }
            }
            if let today = snapshot.today {
                Divider()
                Text("Today").font(.caption2).foregroundStyle(.secondary).textCase(.uppercase)
                TodayStats(today: today)
            }
            if !snapshot.limits.isEmpty {
                Divider()
                Link(destination: BaristaLink.usage.url) {
                    Text("Limits").font(.caption2).foregroundStyle(.secondary).textCase(.uppercase)
                }
                ForEach(snapshot.limits.prefix(4)) { LimitRow(limit: $0) }
            }
            Spacer(minLength: 0)
        }
        .widgetURL(BaristaLink.panel.url)
    }
}

// MARK: Buttons

/// Widget buttons hand the request to the app over a barista:// URL; the app owns every power assertion.
struct KeepAwakeIntent: AppIntent {
    static let title: LocalizedStringResource = "Keep Mac Awake"
    static let openAppWhenRun = false
    @Parameter(title: "Minutes") var minutes: Int
    init() { minutes = 60 }
    init(minutes: Int) { self.minutes = minutes }
    func perform() async throws -> some IntentResult {
        await openBarista(.start(seconds: TimeInterval(minutes * 60)))
        return .result()
    }
}

struct StopTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Keeping Awake"
    static let openAppWhenRun = false
    func perform() async throws -> some IntentResult {
        await openBarista(.stop)
        return .result()
    }
}

@MainActor
func openBarista(_ link: BaristaLink) {
    let url = link.url
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    NSWorkspace.shared.open(url, configuration: configuration)
}
