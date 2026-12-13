import AppKit
import BaristaCore
import SwiftUI

/// Everything at once: whether the Mac is awake and why, how hard it's working, plan limits, and the week.
struct DashboardView: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var session: AwakeSession
    private let accent = CoffeeTheme.accent
    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                metricsRow
                performanceRow
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    tasksCard
                    limitsCard
                    totalsCard(.today)
                    totalsCard(.week)
                }
                if let days = runtime.usage?.dailyActiveSeconds(days: 7), days.contains(where: { $0.seconds > 0 }) {
                    WeekSparkline(days: days, accent: accent) { runtime.onShowUsage?(.history) }
                }
            }
            .padding(24)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
        }
        .tint(accent)
        .onAppear {
            session.refresh()
            runtime.refreshUsage()
            runtime.watchMetrics(true)
        }
        .onDisappear { runtime.watchMetrics(false) }
    }

    // MARK: Hero

    private var hero: some View {
        let manual = session.manualSession
        return HStack(spacing: 18) {
            ZStack {
                Circle().fill(accent.opacity(session.isActive ? 0.18 : 0.06))
                Circle().trim(from: 0, to: manual == nil ? (session.isActive ? 1 : 0) : (manual?.expiresAt == nil ? 1 : max(0.001, 1 - session.progress)))
                    .stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: session.isActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                    .font(.system(size: 26)).foregroundStyle(session.isActive ? accent : .secondary)
            }
            .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 4) {
                Text(session.isActive ? "Awake" : "Resting").font(.system(size: 28, weight: .bold, design: .rounded))
                Text(statusDetail).foregroundStyle(.secondary)
            }
            Spacer()
            if let manual {
                VStack(alignment: .trailing, spacing: 8) {
                    Text(manual.expiresAt == nil ? "∞" : session.menuBarCountdown)
                        .font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                    HStack {
                        if manual.expiresAt != nil { Button("+1 hour") { session.addTime(3600) } }
                        Button("Stop") { session.stopManual() }.buttonStyle(.borderedProminent)
                    }
                    .controlSize(.large)
                }
            } else {
                HStack(spacing: 6) {
                    ForEach([(900.0, "15m"), (3600, "1h"), (14400, "4h")], id: \.0) { seconds, label in
                        Button(label) { runtime.startManual(seconds: seconds) }
                    }
                    Button("∞") { runtime.startManual(seconds: nil) }
                }
                .controlSize(.large)
                .disabled(session.batteryBlocked)
            }
        }
        .padding(20)
        .background(
            LinearGradient(colors: [accent.opacity(session.isActive ? 0.16 : 0.05), .clear], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.primary.opacity(0.06)))
    }
    private var statusDetail: String {
        if session.batteryBlocked { return "Battery protection is on. Connect power to start." }
        if let manual = session.manualSession {
            return manual.expiresAt.map { "Your timer runs until \($0.formatted(date: .omitted, time: .shortened))." } ?? "Your timer runs until you stop it."
        }
        let count = session.sessions.count
        return count == 0 ? "Nothing is keeping your Mac awake." : "\(count) \(count == 1 ? "task is" : "tasks are") keeping your Mac awake."
    }

    // MARK: Metrics

    private var metricsRow: some View {
        let metrics = runtime.metrics
        return HStack(spacing: 14) {
            Gauge(title: "CPU", value: metrics?.cpuPercent, detail: "all cores", symbol: "cpu")
            Gauge(title: "Memory", value: metrics?.memoryPercent,
                  detail: metrics.map { "\(bytes($0.memoryUsed)) of \(bytes($0.memoryTotal))" } ?? "…", symbol: "memorychip")
            Gauge(title: "Storage", value: metrics?.diskUsedPercent,
                  detail: metrics.map { "\(bytes($0.diskFree)) free" } ?? "…", symbol: "internaldrive")
            if let battery = metrics?.battery {
                Gauge(title: "Battery", value: Double(battery.percent), detail: battery.onBattery ? "On battery" : "Plugged in",
                      symbol: battery.onBattery ? "battery.75percent" : "bolt.fill", invert: true)
            } else {
                Gauge(title: "Uptime", value: nil, detail: metrics.map { uptime($0.uptime) } ?? "…", symbol: "clock")
            }
        }
        .overlay(alignment: .topTrailing) {
            if let thermal = metrics?.thermal, thermal == "serious" || thermal == "critical" {
                Label("Running hot", systemImage: "thermometer.high").font(.caption.weight(.semibold))
                    .foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.red, in: Capsule()).offset(y: -10)
            }
        }
    }
    /// Load, memory pressure, swap, power, heat, and uptime: one line of pills.
    private var performanceRow: some View {
        let m = runtime.metrics
        return HStack(spacing: 8) {
            if let m {
                pill("speedometer", "Load \(m.load.first.map { String(format: "%.1f", $0) } ?? "–") / \(m.cores) cores",
                     warn: (m.load.first ?? 0) > Double(m.cores))
                pill("memorychip", "Pressure \(m.memoryPressure)", warn: m.memoryPressure != "normal")
                pill("arrow.left.arrow.right", "Swap \(bytes(m.swapUsed))", warn: m.swapUsed > 4 << 30)
                pill(m.lowPowerMode ? "leaf.fill" : "bolt", m.lowPowerMode ? "Low Power Mode" : (m.battery?.onBattery == true ? "On battery" : "On power"), warn: false)
                pill("thermometer.medium", "Thermal \(m.thermal)", warn: m.thermal == "serious" || m.thermal == "critical")
                pill("clock", "Up \(uptime(m.uptime))", warn: false)
            }
            Spacer(minLength: 0)
        }
    }
    private func pill(_ symbol: String, _ text: String, warn: Bool) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.medium)).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background((warn ? Color.orange : Color.primary).opacity(warn ? 0.18 : 0.06), in: Capsule())
            .foregroundStyle(warn ? .orange : .secondary)
    }
    private func bytes(_ value: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory) }
    private func uptime(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
    }

    // MARK: Cards

    private var tasksCard: some View {
        let tasks = session.sessions.filter { $0.source != .manual }
        return Card(title: "Keeping awake", symbol: "sparkles") {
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
        return Card(title: "Limits", symbol: "gauge.with.dots.needle.67percent", action: ("Details", { runtime.onShowUsage?(.overview) })) {
            if plans.isEmpty {
                Text(runtime.usage == nil ? "Loading…" : "No plan limits yet. Connect Claude Code or Codex under Agents.")
                    .foregroundStyle(.secondary).font(.callout)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(plans, id: \.name) { plan in
                        ForEach(plan.windows.prefix(2), id: \.id) { window in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("\(plan.name) · \(window.label)").font(.callout)
                                    Spacer()
                                    Text("\(Int(window.usedPercent.rounded()))%").monospacedDigit().font(.callout.weight(.semibold))
                                        .foregroundStyle(window.pace == "over" ? .orange : .primary)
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
        }
    }

    private func totalsCard(_ period: UsagePeriod) -> some View {
        let usage = runtime.usage?.periods.first { $0.period == period }
        return Card(title: period.label, symbol: period == .today ? "sun.max" : "calendar") {
            if let usage {
                HStack(alignment: .firstTextBaseline, spacing: 22) {
                    metric(Duration.seconds(usage.activeSeconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow)), "active")
                    metric(usage.totalTokens.formatted(.number.notation(.compactName)), "tokens")
                    metric(usage.estimatedCost.formatted(.currency(code: "USD").precision(.fractionLength(0))), "est. cost")
                }
                if let top = usage.projects.max(by: { $0.totals.activeSeconds < $1.totals.activeSeconds }), top.totals.activeSeconds > 0 {
                    Label(top.name, systemImage: "folder").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                Text("Loading…").foregroundStyle(.secondary)
            }
        }
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// A ring gauge with a title and one line of detail.
struct Gauge: View {
    let title: String
    let value: Double?
    let detail: String
    let symbol: String
    /// Battery: low is bad, so color by what's left instead of what's used.
    var invert = false

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().stroke(.primary.opacity(0.08), lineWidth: 6)
                Circle().trim(from: 0, to: (value ?? 0) / 100)
                    .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.5), value: value)
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            }
            .frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value.map { "\(Int($0.rounded()))%" } ?? detail).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                if value != nil { Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
    private var color: Color {
        let level = invert ? 100 - (value ?? 0) : (value ?? 0)
        return level >= 90 ? .red : level >= 75 ? .orange : CoffeeTheme.accent
    }
}

/// A rounded dashboard card with a title row and an optional action on the right.
private struct Card<Content: View>: View {
    let title: String
    let symbol: String
    var action: (String, () -> Void)? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: symbol).font(.headline)
                Spacer()
                if let action { Button(action.0, action: action.1).buttonStyle(.link).font(.callout) }
            }
            content()
        }
        .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
