import AppKit
import BaristaCore
import SwiftUI

/// Everything at once: whether the Mac is awake and why, your timer, plan limits, and this week's work.
struct DashboardView: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var session: AwakeSession
    private let accent = CoffeeTheme.accent
    private let grid = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                statusCard
                LazyVGrid(columns: grid, alignment: .leading, spacing: 14) {
                    tasksCard
                    limitsCard
                    totalsCard(.today)
                    totalsCard(.week)
                }
                if let days = runtime.usage?.dailyActiveSeconds(days: 7), days.contains(where: { $0.seconds > 0 }) {
                    WeekSparkline(days: days, accent: accent) { runtime.onShowUsage?(.history) }
                }
            }
            .padding(20)
        }
        .frame(minWidth: 640, minHeight: 520)
        .background(.background)
        .tint(accent)
        .onAppear {
            session.refresh()
            runtime.refreshUsage()
        }
    }

    // MARK: Cards

    private var statusCard: some View {
        HStack(spacing: 16) {
            Image(systemName: session.isActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                .font(.system(size: 30)).foregroundStyle(session.isActive ? accent : .secondary)
                .frame(width: 56, height: 56)
                .background((session.isActive ? accent : Color.secondary).opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(session.isActive ? "Your Mac is awake" : "Your Mac can sleep").font(.title2.weight(.semibold))
                Text(statusDetail).foregroundStyle(.secondary)
            }
            Spacer()
            if let manual = session.manualSession {
                if manual.expiresAt != nil {
                    Button("Add 1 hour") { session.addTime(3600) }
                }
                Button("Stop your timer") { session.stopManual() }.buttonStyle(.borderedProminent)
            } else {
                Menu("Keep awake") {
                    Button("15 minutes") { runtime.startManual(seconds: 900) }
                    Button("1 hour") { runtime.startManual(seconds: 3600) }
                    Button("4 hours") { runtime.startManual(seconds: 14400) }
                    Button("Until stopped") { runtime.startManual(seconds: nil) }
                } primaryAction: { runtime.startManual(seconds: 3600) }
                .fixedSize()
                .disabled(session.batteryBlocked)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    private var statusDetail: String {
        if session.batteryBlocked { return "Battery protection is on. Connect power to start a session." }
        if let manual = session.manualSession {
            return manual.expiresAt == nil ? "Your timer runs until you stop it." : "Your timer: \(session.menuBarCountdown) left."
        }
        let count = session.sessions.count
        return count == 0 ? "Nothing is keeping it awake." : "\(count) \(count == 1 ? "task is" : "tasks are") keeping it awake."
    }

    private var tasksCard: some View {
        let tasks = session.sessions.filter { $0.source != .manual }
        return card("Keeping your Mac awake", symbol: "sparkles") {
            if tasks.isEmpty {
                Text("No agents, commands, or apps right now.").foregroundStyle(.secondary).font(.callout)
            } else {
                VStack(spacing: 6) { ForEach(tasks) { TaskRow(lease: $0, session: session) } }
                if tasks.count > 1 {
                    Button("Stop all") { session.stop() }.controlSize(.small)
                        .help("Lets your Mac sleep again. Commands and agents keep running.")
                }
            }
        }
    }

    private var limitsCard: some View {
        let plans = runtime.usage?.limits.filter(\.available) ?? []
        return card("Plan limits", symbol: "gauge.with.dots.needle.50percent") {
            if plans.isEmpty {
                Text(runtime.usage == nil ? "Loading…" : "No plan limits yet. Connect Claude Code or Codex in Settings → Agents.")
                    .foregroundStyle(.secondary).font(.callout)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(plans, id: \.name) { plan in
                        ForEach(plan.windows.prefix(2), id: \.id) { window in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text("\(plan.name) · \(window.label)").font(.callout)
                                    Spacer()
                                    Text("\(Int(window.usedPercent.rounded()))%").monospacedDigit()
                                        .foregroundStyle(window.pace == "over" ? .orange : .secondary)
                                }
                                ProgressView(value: min(window.usedPercent, 100), total: 100)
                                    .tint(window.usedPercent >= 95 ? .red : window.pace == "over" ? .orange : accent)
                                if let reset = window.resetsAt {
                                    Text("Resets \(reset, style: .relative)").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            Button("Open Usage & Limits…") { runtime.onShowUsage?(.overview) }.buttonStyle(.link)
        }
    }

    private func totalsCard(_ period: UsagePeriod) -> some View {
        let usage = runtime.usage?.periods.first { $0.period == period }
        return card(period.label, symbol: period == .today ? "sun.max" : "calendar") {
            if let usage {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    metric(Duration.seconds(usage.activeSeconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow)), "active")
                    metric(usage.totalTokens.formatted(.number.notation(.compactName)), "tokens")
                    metric(usage.estimatedCost.formatted(.currency(code: "USD").precision(.fractionLength(0))), "est. cost")
                }
                if let top = usage.projects.max(by: { $0.totals.activeSeconds < $1.totals.activeSeconds }), top.totals.activeSeconds > 0 {
                    Text("Most time: \(top.name)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                Text("Loading…").foregroundStyle(.secondary)
            }
        }
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func card<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

@MainActor
final class DashboardWindowController {
    private var window: NSWindow?
    private let runtime: AppRuntime
    init(runtime: AppRuntime) { self.runtime = runtime }

    func show() {
        if window == nil {
            let controller = NSHostingController(rootView: DashboardView(runtime: runtime, session: runtime.session))
            let window = NSWindow(contentViewController: controller)
            window.title = "Barista Dashboard"
            window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            window.setContentSize(NSSize(width: 720, height: 600))
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("BaristaDashboard")
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
