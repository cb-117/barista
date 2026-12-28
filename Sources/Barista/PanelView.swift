import AppKit
import BaristaCore
import SwiftUI

struct CoffeeTheme {
    static let canvas = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.112, green: 0.112, blue: 0.118, alpha: 1)
            : .windowBackgroundColor
    })
    static let accent = Color(red: 0.78, green: 0.35, blue: 0.17)
}

enum BrewDuration: String, CaseIterable {
    case quarter = "15m", hour = "1h", fourHours = "4h", indefinite = "∞"
    case custom = "custom", untilTime = "until"
    static let quick: [BrewDuration] = [.quarter, .hour, .fourHours, .indefinite]
    var quickSeconds: TimeInterval? {
        switch self {
        case .quarter: 900
        case .hour: 3600
        case .fourHours: 14400
        default: nil
        }
    }
    var accessibilityName: String {
        switch self {
        case .quarter: "15 minutes"
        case .hour: "1 hour"
        case .fourHours: "4 hours"
        case .indefinite: "Until stopped"
        case .custom: "Custom minutes"
        case .untilTime: "Until a time"
        }
    }
}

struct CoffeePopover: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var session: AwakeSession
    @AppStorage("brewDuration") private var duration: BrewDuration = .hour
    @AppStorage("customMinutes") private var customMinutes = 45
    @AppStorage("keepDisplayAwake") private var keepDisplayAwake = true
    @State private var customText = "45"
    @State private var until = Date().addingTimeInterval(3600)
    @State private var inputError: String?
    private let accent = CoffeeTheme.accent

    init(runtime: AppRuntime) {
        self.runtime = runtime
        session = runtime.session
    }
    private var tasks: [CoffeeLease] { session.sessions.filter { $0.source != .manual } }

    @AppStorage("compactPanel") private var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var availableHeight: CGFloat = 600

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let notice = runtime.notice {
                        NoticeBanner(text: runtime.privacyMode ? "Open Barista to review your settings." : notice,
                                     actionTitle: runtime.noticePane.map { _ in "Open System Settings" },
                                     action: { if let pane = runtime.noticePane { runtime.openSystemSettings(pane) } }) { runtime.notice = nil }
                    }
                    if session.batteryBlocked {
                        Label("Battery protection is on. Connect power to start.", systemImage: "battery.25")
                            .font(.caption).foregroundStyle(accent)
                    }
                    if session.manualSession == nil {
                        if !compact { durationPicker }
                        if !compact {
                            Toggle("Keep display on", isOn: $keepDisplayAwake)
                                .toggleStyle(.switch).controlSize(.small)
                        }
                    }
                    timerControls
                    if let error = inputError ?? session.error {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                    if !compact {
                        if session.manualSession != nil {
                            Toggle("Keep display on", isOn: $keepDisplayAwake)
                                .toggleStyle(.switch).controlSize(.small)
                        }
                        if !tasks.isEmpty { taskList }
                        if let schedule = runtime.scheduleSummary {
                            HStack {
                                Label(schedule.text, systemImage: "calendar").font(.caption).foregroundStyle(.secondary)
                                if schedule.paused { Button("Resume") { runtime.resumeSchedule() } }
                            }
                        }
                        if session.isActive { glance }
                        if let update = runtime.visibleUpdate { UpdateBanner(update: update, runtime: runtime) }
                        if !runtime.agentsToSuggest.isEmpty { AgentSuggestionBanner(runtime: runtime) }
                    }
                }.padding(.horizontal, 2).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .padding(16)
        .frame(width: 360, height: min(availableHeight, compact ? 240 : tasks.isEmpty ? 450 : 574))
        .background(scheme == .dark ? Color.black.opacity(0.14) : .clear)
        .workspaceChange(compact)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: tasks.count)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: session.manualSession != nil)
        .onChange(of: keepDisplayAwake) { session.keepDisplayAwake = $0 }
        .tint(accent)
        // A typing mistake from the last time the panel was open shouldn't hide a newer start failure.
        .onReceive(runtime.panelWillShow) {
            inputError = nil
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            availableHeight = max(180, (screen?.visibleFrame.height ?? 640) - 36)
        }
        .onAppear { runtime.watchMetrics(true) }
        .onDisappear { runtime.watchMetrics(false) }
        .onAppear {
            session.refresh()
            runtime.refreshAgentStatus()
            runtime.refreshUsage()
            customMinutes = min(1440, max(1, customMinutes))
            customText = String(customMinutes)
        }
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: session.isActive ? "cup.and.saucer.fill" : "cup.and.saucer").foregroundStyle(accent)
            Text("Barista").font(.system(size: 15, weight: .semibold, design: .rounded))
            Spacer()
            Circle().fill(session.isActive ? Color.green : Color.secondary.opacity(0.4)).frame(width: 6, height: 6)
            Text(session.isActive ? "Awake" : "Resting").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Button { compact.toggle() } label: {
                Image(systemName: compact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
            }
            .buttonStyle(.plain).help(compact ? "Expand panel" : "Compact panel")
            .accessibilityLabel(compact ? "Expand panel" : "Compact panel")
            Button { runtime.onShowDashboard?() } label: {
                Image(systemName: "arrow.up.forward.app").font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 22)
                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                    .foregroundStyle(accent)
                    .accessibilityLabel("Open Barista")
            }
            .buttonStyle(.plain)
            .help("Open Barista: Dashboard, Limits, Agents, and Settings")
            .focusable(false)
            .padding(.leading, 6)
        }
        .accessibilityElement(children: .contain)
    }

    private var durationPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(BrewDuration.quick, id: \.self) { option in
                    chip(option.rawValue, selected: duration == option, label: option.accessibilityName) {
                        duration = option; inputError = nil
                    }
                }
                moreMenu
            }
            if duration == .custom {
                HStack {
                    Text("Minutes").font(.system(size: 12))
                    Spacer()
                    TextField("1–1,440", text: $customText).textFieldStyle(.roundedBorder).frame(width: 64)
                        .accessibilityLabel("Custom duration in minutes")
                        .onSubmit(startSession)
                    Stepper("", value: $customMinutes, in: CustomDuration.minutes).labelsHidden()
                }
                .onChange(of: customText) { text in
                    inputError = nil
                    if let minutes = CustomDuration.parse(text) { customMinutes = minutes }
                }
                .onChange(of: customMinutes) { value in
                    if CustomDuration.parse(customText) != value { customText = String(value) }
                }
            }
            if duration == .untilTime {
                HStack {
                    Text("Awake until").font(.system(size: 12))
                    Spacer()
                    DatePicker("End time", selection: $until, in: Date()...Date().addingTimeInterval(86400),
                               displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden().datePickerStyle(.compact).controlSize(.small)
                }
            }
        }
    }

    private var moreMenu: some View {
        let selected = duration == .custom || duration == .untilTime
        return Menu {
            Button("Custom minutes…") { duration = .custom; inputError = nil }
            Button("Until a time…") { duration = .untilTime; inputError = nil }
            Divider()
            Menu("While an app runs") {
                let apps = runtime.runningApps
                if apps.isEmpty { Text("No running apps") }
                ForEach(apps, id: \.processIdentifier) { app in
                    Button(app.localizedName ?? "Application") { runtime.watch(app) }
                }
            }
            .disabled(session.batteryBlocked)
        } label: {
            Text(selected ? (duration == .custom ? "\(customMinutes)m" : "Until") : "More")
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .tint(selected ? accent : .primary)
        .frame(maxWidth: .infinity).frame(height: 30)
        .foregroundStyle(selected ? accent : .primary)
        .background(chipBackground(selected), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(chipBorder(selected)) }
        .accessibilityLabel("More durations")
    }

    private func chip(_ title: String, selected: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: selected ? .semibold : .medium))
                .frame(maxWidth: .infinity).frame(height: 30)
                .foregroundStyle(selected ? accent : .primary)
                .background(chipBackground(selected), in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(chipBorder(selected)) }
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain).accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func chipBackground(_ selected: Bool) -> Color { selected ? accent.opacity(0.11) : Color.primary.opacity(0.04) }
    private func chipBorder(_ selected: Bool) -> Color { selected ? accent.opacity(0.5) : Color.primary.opacity(0.06) }

    @ViewBuilder private var timerControls: some View {
        if let manual = session.manualSession {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(accent.opacity(0.15), lineWidth: 5)
                    Circle().trim(from: 0, to: manual.expiresAt == nil ? 1 : max(0, 1 - session.progress))
                        .stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                    Image(systemName: "cup.and.saucer.fill").foregroundStyle(accent).font(.title2)
                }.frame(width: 54, height: 54).accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text(manual.expiresAt.map { AwakeSession.formatTime($0.timeIntervalSince(session.currentDate)) } ?? "Until stopped")
                        .font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("Your timer").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Stop timer") { session.stopManual() }.help("Other tasks stay awake")
            }.padding(.vertical, 4)
            if manual.expiresAt != nil {
                HStack {
                    pill("+15 min") { session.addTime(900) }.disabled(!session.canAddTime(900))
                    pill("+1 hour") { session.addTime(3600) }.disabled(!session.canAddTime(3600))
                }
            }
        } else {
            if !session.isActive && !compact {
                VStack(spacing: 8) {
                    Image(systemName: "cup.and.saucer.fill").font(.system(size: 42)).foregroundStyle(accent)
                    Text("Ready when you are").font(.headline)
                }.frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            Button {
                if compact && [.untilTime, .custom].contains(duration) { compact = false }
                else { startSession() }
            } label: {
                Label(compact && [.untilTime, .custom].contains(duration) ? "Choose duration" : startTitle, systemImage: "timer")
                    .frame(maxWidth: .infinity).padding(.vertical, 5)
            }
            .controlSize(.large).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            .disabled(session.batteryBlocked)
        }
        if compact && !tasks.isEmpty {
            Text("\(tasks.count) active \(tasks.count == 1 ? "task" : "tasks")")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    /// At a glance: this Mac's CPU and memory, the two busiest plan limits, and today's spend.
    /// Each part opens the matching page in Barista.
    private var glance: some View {
        let metrics = runtime.metrics
        let windows = (runtime.usage?.limits ?? []).filter(\.available)
            .flatMap { plan in plan.windows.map { (plan, $0) } }
            .sorted { $0.1.usedPercent > $1.1.usedPercent }.prefix(2)
        let today = runtime.usage?.periods.first { $0.period == .today }
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                miniGauge("CPU", metrics?.cpuPercent)
                miniGauge("RAM", metrics?.memoryPercent)
                miniGauge("Disk", metrics?.diskUsedPercent)
                if let today, today.estimatedCost > 0 {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(today.estimatedCost.formatted(.currency(code: "USD").precision(.fractionLength(0))))
                            .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text("API est.").font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { runtime.onShowDashboard?() }
            .help("Open the Dashboard")
            ForEach(Array(windows.enumerated()), id: \.offset) { _, pair in
                let (plan, window) = pair
                Button { runtime.onShowUsage?(.overview) } label: {
                    HStack(spacing: 8) {
                        VendorLogo(vendor: VendorLogo.vendor(plan.agent), fallback: "gauge", size: 13).accessibilityHidden(true)
                        Text("\(plan.agent == .claude ? "Claude" : "ChatGPT") \(window.label)").font(.system(size: 11)).foregroundStyle(.secondary)
                            .frame(width: 104, alignment: .leading).lineLimit(1)
                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule().fill(window.usedPercent >= 95 ? Color.red : window.pace == "over" ? Color.orange : accent)
                                    .frame(width: geometry.size.width * min(1, window.usedPercent / 100))
                            }
                        }
                        .frame(height: 6)
                        Text("\(Int(window.usedPercent.rounded()))%").font(.system(size: 11, weight: .semibold)).monospacedDigit().frame(width: 34, alignment: .trailing)
                    }
                }
                .buttonStyle(.plain)
                .help("Open Limits")
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }
    private func miniGauge(_ title: String, _ value: Double?) -> some View {
        HStack(spacing: 6) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.1), lineWidth: 3)
                Circle().trim(from: 0, to: (value ?? 0) / 100)
                    .stroke((value ?? 0) >= 90 ? Color.red : (value ?? 0) >= 75 ? Color.orange : accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: value)
            }
            .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 0) {
                Text(value.map { "\(Int($0.rounded()))%" } ?? "–").font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(title).font(.system(size: 9)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(accent.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Says how long the button will keep the Mac awake, so the choice above it is never ambiguous.
    private var startTitle: String {
        switch duration {
        case .quarter: "Keep awake for 15 minutes"
        case .hour: "Keep awake for 1 hour"
        case .fourHours: "Keep awake for 4 hours"
        case .indefinite: "Keep awake until stopped"
        case .custom: "Keep awake for \(customMinutes) min"
        case .untilTime: "Keep awake until \(until.formatted(date: .omitted, time: .shortened))"
        }
    }

    private var taskList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(session.manualSession == nil ? "Keeping your Mac awake" : "Also keeping your Mac awake")
                Spacer()
                Text("\(tasks.count)").monospacedDigit()
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 6) { ForEach(tasks) { TaskRow(lease: $0, session: session) } }
            }
            .frame(height: min(CGFloat(tasks.count) * 70, 203))
        }
    }

    private var usageButtonTitle: String {
        if let limits = runtime.limitsSummary { return limits }
        if let today = runtime.usage?.periods.first, today.totalTokens > 0 {
            return "Today \(UsageReport.formatTokens(today.totalTokens)) tokens"
        }
        return "Usage & limits"
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if session.sessions.count > 1 {
                Button("Stop all") { session.stop() }
                    .accessibilityHint("Lets your Mac sleep again. Commands and agents keep running.")
                    .help("End every awake session. Commands and agents keep running.")
            }
            // Without limits the button shows tokens, so open a page that has them.
            Button { runtime.onShowUsage?(runtime.limitsSummary == nil && (runtime.usage?.periods.first?.totalTokens ?? 0) > 0 ? .projects : .overview) } label: {
                Label(usageButtonTitle, systemImage: "chart.bar").lineLimit(1)
            }
            .help("Usage & Limits: your plan limits and each agent’s tokens. Costs are API-price estimates, not your subscription bill.")
            Spacer()
            Button { runtime.onShowDashboard?() } label: { Image(systemName: "square.grid.2x2") }
                .help("Dashboard").accessibilityLabel("Dashboard")
            Button { runtime.onShowSettings?() } label: { Image(systemName: "gearshape") }
                .help("Settings").accessibilityLabel("Settings")
                .keyboardShortcut(",", modifiers: .command)
            Button { NSApplication.shared.terminate(nil) } label: { Image(systemName: "power") }
                .help("Quit Barista").accessibilityLabel("Quit Barista")
        }
        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
    }

    private func startSession() {
        var seconds = duration.quickSeconds
        switch duration {
        case .custom:
            guard let value = CustomDuration.parse(customText) else { inputError = "Enter whole minutes from 1 to 1,440."; return }
            customMinutes = value
            seconds = TimeInterval(value * 60)
        case .untilTime:
            seconds = until.timeIntervalSinceNow
            guard let seconds, seconds > 0, seconds <= 86400 else { inputError = "Choose a time within the next 24 hours."; return }
        default: break
        }
        inputError = nil
        runtime.startManual(seconds: seconds)
    }
}
