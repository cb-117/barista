import AppIntents
import BaristaCore
import SwiftUI
import WidgetKit

struct BaristaWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var options: WidgetOptions { entry.options }

    private var accent: Color {
        switch options.accent {
        case .espresso: scheme == .dark ? Color(red: 1, green: 0.62, blue: 0.34) : Color(red: 0.69, green: 0.29, blue: 0.09)
        case .sage: scheme == .dark ? .mint : Color(red: 0.06, green: 0.43, blue: 0.36)
        case .system: .accentColor
        }
    }

    private var scope: String { "\(options.agent.label) · \(options.period.label)" }
    private var summary: WidgetSnapshot.Summary? {
        entry.snapshot?.summaries?.first { $0.agent == options.agent.rawValue && $0.period == options.period.rawValue }
    }
    private var limits: [WidgetSnapshot.Limit] {
        (entry.snapshot?.limits ?? []).filter { options.agent == .all || $0.agent == options.agent.rawValue }
            .sorted { $0.usedPercent > $1.usedPercent }
    }

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                switch family {
                case .systemSmall:
                    primary(snapshot)
                case .systemMedium:
                    HStack(spacing: 12) {
                        primary(snapshot).frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            if !limits.isEmpty {
                                limitList(count: 2)
                            } else {
                                taskList(snapshot, count: 2)
                            }
                            Spacer(minLength: 0)
                            if snapshot.privacy != true && options.metric == .status {
                                UsageRow(summary: summary, scope: scope)
                            } else if options.metric != .status {
                                TimerValue(snapshot: snapshot).font(.callout.bold())
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                default:
                    VStack(alignment: .leading, spacing: 10) {
                        header(snapshot)
                        HStack {
                            number(snapshot)
                            Spacer()
                            action(snapshot)
                        }
                        if snapshot.privacy != true {
                            Divider()
                            UsageRow(summary: summary, scope: scope)
                        }
                        Divider()
                        taskList(snapshot, count: limits.isEmpty ? 5 : 2)
                        if !limits.isEmpty {
                            Divider()
                            limitList(count: 2)
                        }
                        Spacer(minLength: 0)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "cup.and.saucer").font(.largeTitle).foregroundStyle(accent)
                    Text("Open Barista to start").font(.callout).multilineTextAlignment(.center)
                }
            }
        }
        .widgetURL(BaristaLink.panel.url)
        .tint(accent)
        .transaction { if reduceMotion { $0.disablesAnimations = true } }
    }

    private func primary(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            header(snapshot)
            Spacer(minLength: 0)
            number(snapshot)
            Spacer(minLength: 0)
            action(snapshot)
        }
    }

    private func header(_ snapshot: WidgetSnapshot) -> some View {
        HStack(spacing: 5) {
            Image(systemName: snapshot.awake ? "cup.and.saucer.fill" : "cup.and.saucer")
                .foregroundStyle(snapshot.awake ? accent : .secondary).widgetAccentable().accessibilityHidden(true)
            Text(snapshot.awake ? "Awake" : "Resting").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if snapshot.privacy == true {
                Image(systemName: "lock.fill").font(.caption2).accessibilityLabel("Privacy mode")
            }
        }
    }

    @ViewBuilder private func number(_ snapshot: WidgetSnapshot) -> some View {
        Group {
            if options.metric == .status || snapshot.privacy == true {
                TimerValue(snapshot: snapshot)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(scope).font(.caption2).foregroundStyle(.secondary)
                    Text(summary?.display(options.metric) ?? "No data")
                    Text(options.metric.label).font(.caption).foregroundStyle(.secondary)
                }
                .privacySensitive()
            }
        }
        .font(.system(size: 28, weight: .semibold, design: .rounded))
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.62)
        .contentTransition(reduceMotion ? .identity : .numericText())
    }

    private func action(_ snapshot: WidgetSnapshot) -> some View {
        Group {
            if snapshot.timer != nil {
                Button(intent: StopTimerIntent()) { Label("Stop timer", systemImage: "stop.fill") }
                    .accessibilityHint("Other tasks keep their awake sessions.")
            } else {
                Button(intent: KeepAwakeIntent(minutes: 60)) { Label("1 hour", systemImage: "plus") }
                    .accessibilityLabel("Keep Mac awake for one hour")
            }
        }
        .font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8).buttonStyle(.bordered)
    }

    private func taskList(_ snapshot: WidgetSnapshot, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Tasks · \(snapshot.tasks.count)").font(.caption.bold()).foregroundStyle(.secondary)
            if snapshot.tasks.isEmpty {
                Text("No active tasks").foregroundStyle(.secondary)
            }
            ForEach(snapshot.tasks.prefix(count)) { task in
                HStack(spacing: 5) {
                    Image(systemName: task.symbol).foregroundStyle(accent).accessibilityHidden(true)
                    Text(options.names && snapshot.privacy != true ? task.title : task.kind.rawValue.capitalized)
                        .lineLimit(1).privacySensitive()
                    Spacer(minLength: 4)
                    if let progress = task.progress {
                        Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.caption)
    }

    private func limitList(count: Int) -> some View {
        Link(destination: BaristaLink.usage.url) {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(limits.prefix(count)) { limit in
                    VStack(spacing: 2) {
                        HStack(spacing: 3) {
                            Text("\(limit.name) · \(limit.label)").lineLimit(1).minimumScaleFactor(0.75)
                            Spacer(minLength: 0)
                            if limit.pace == "over" {
                                Image(systemName: "exclamationmark.triangle.fill").accessibilityLabel("Running out early")
                            }
                            Text("\(Int(limit.usedPercent.rounded()))%").monospacedDigit()
                        }
                        ProgressView(value: min(100, max(0, limit.usedPercent)), total: 100)
                            .tint(limit.pace == "over" ? .orange : accent).accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.caption).privacySensitive()
        }
    }
}

private extension WidgetSnapshot.Task {
    var symbol: String {
        switch kind {
        case .agent: "sparkles"
        case .command: "terminal"
        case .app: "app"
        case .scheduled: "calendar"
        }
    }
}

private extension FocusMetric {
    var label: String {
        switch self { case .tokens: "Tokens"; case .cost: "API estimate"; case .active: "Active time"; case .status: "Status" }
    }
}

private extension WidgetSnapshot.Summary {
    func display(_ metric: FocusMetric) -> String {
        switch metric {
        case .tokens: tokens?.formatted(.number.notation(.compactName)) ?? "Unavailable"
        case .cost: cost.map { UsageReport.formatCost($0) } ?? "No price"
        case .active: Duration.seconds(activeSeconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: 2))
        case .status: ""
        }
    }
}

private struct UsageRow: View {
    let summary: WidgetSnapshot.Summary?
    let scope: String
    var body: some View {
        Link(destination: BaristaLink.usage.url) {
            VStack(alignment: .leading, spacing: 2) {
                Text(scope).font(.caption2).foregroundStyle(.secondary)
                if let summary {
                    HStack(spacing: 8) {
                        ForEach([FocusMetric.tokens, .cost, .active], id: \.rawValue) { metric in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(summary.display(metric)).font(.caption.weight(.semibold)).monospacedDigit()
                                Text(metric.label).font(.caption2).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                } else { Text("No usage data").font(.caption) }
            }
            .lineLimit(1).minimumScaleFactor(0.7).privacySensitive()
        }
    }
}

private struct TimerValue: View {
    let snapshot: WidgetSnapshot
    var body: some View {
        if let timer = snapshot.timer {
            if timer.indefinite { Text("∞").accessibilityLabel("Until stopped") }
            else if let end = timer.endsAt {
                let now = Date()
                Text(timerInterval: now...max(now, end), countsDown: true)
                    .accessibilityLabel("Time remaining").accessibilityValue(Text(end, style: .relative))
            }
        } else if !snapshot.tasks.isEmpty {
            Text("\(snapshot.tasks.count) \(snapshot.tasks.count == 1 ? "task" : "tasks")")
        } else {
            Text("Mac can sleep").font(.callout).foregroundStyle(.secondary)
        }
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
