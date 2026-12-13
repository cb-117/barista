import AppKit
import BaristaCore
import SwiftUI

struct CoffeeTheme {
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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let notice = runtime.notice {
                NoticeBanner(text: notice, actionTitle: runtime.noticePane.map { _ in "Open System Settings" },
                             action: { if let pane = runtime.noticePane { runtime.openSystemSettings(pane) } }) { runtime.notice = nil }
            }
            if let update = runtime.visibleUpdate { UpdateBanner(update: update, runtime: runtime) }
            if !runtime.agentsToSuggest.isEmpty { AgentSuggestionBanner(runtime: runtime) }
            if session.batteryBlocked {
                Label("Battery protection is on. Connect power to start a session.", systemImage: "battery.25")
                    .font(.system(size: 11)).foregroundStyle(accent)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
            }
            // With no timer of your own, what's keeping the Mac awake matters most: show it first.
            if session.manualSession == nil && !tasks.isEmpty { taskList }
            brewRing
            if session.manualSession == nil { durationPicker }
            HStack {
                Text("Keep display on").font(.system(size: 12))
                Spacer()
                Toggle("Keep display on", isOn: $keepDisplayAwake).labelsHidden()
                    .toggleStyle(.switch).controlSize(.small)
            }
            .onChange(of: keepDisplayAwake) { session.keepDisplayAwake = $0 }
            if let error = inputError ?? session.error {
                Text(error).font(.caption).foregroundStyle(.red).accessibilityLabel("Error: \(error)")
            }
            if session.manualSession != nil && !tasks.isEmpty { taskList }
            if let schedule = runtime.scheduleSummary {
                HStack(spacing: 6) {
                    Label(schedule.text, systemImage: "calendar").font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if schedule.paused {
                        Button("Resume") { runtime.resumeSchedule() }
                            .buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
                            .help("Keep your Mac awake for the rest of these scheduled hours")
                    }
                }
            }
            glance
            if !session.history.isEmpty { recentList }
            if let days = runtime.usage?.dailyActiveSeconds(days: 7), days.contains(where: { $0.seconds > 0 }) {
                WeekSparkline(days: days, accent: accent) { runtime.onShowUsage?(.history) }
            }
            footer
        }
        .padding(18)
        .frame(width: 320)
        .tint(accent)
        // A typing mistake from the last time the panel was open shouldn't hide a newer start failure.
        .onReceive(runtime.panelWillShow) { inputError = nil }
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
            Text("barista").font(.system(size: 16, weight: .bold, design: .rounded))
            Spacer()
            Circle().fill(session.isActive ? Color.green : Color.secondary.opacity(0.4)).frame(width: 6, height: 6)
            Text(session.isActive ? "Awake" : "Resting").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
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
        .accessibilityElement(children: .combine)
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

    /// The panel's hero: one big ring. Resting, it says BREW and starts the chosen duration; awake, it
    /// fills with your timer's progress, counts down, and stops on click.
    private var brewRing: some View {
        let manual = session.manualSession
        let running = manual != nil
        let progress = running ? (manual?.expiresAt == nil ? 1 : session.progress) : 0
        return VStack(spacing: 10) {
            Button {
                if running { session.stopManual() } else { startSession() }
            } label: {
                ZStack {
                    Circle().fill(RadialGradient(colors: [accent.opacity(running ? 0.22 : 0.10), .clear],
                                                 center: .center, startRadius: 10, endRadius: 110))
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 8)
                    Circle().trim(from: 0, to: manual?.expiresAt == nil ? 1 : max(0.001, 1 - progress))
                        .stroke(AngularGradient(colors: [accent.opacity(0.6), accent, Color(red: 0.95, green: 0.62, blue: 0.38)], center: .center),
                                style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .opacity(running ? 1 : 0)
                        .animation(.easeInOut(duration: 0.6), value: progress)
                    if !running {
                        Circle().stroke(accent.opacity(0.85), lineWidth: 2.5)
                    }
                    VStack(spacing: 4) {
                        if let manual {
                            Text(manual.expiresAt.map { AwakeSession.formatTime($0.timeIntervalSince(session.currentDate)) } ?? "∞")
                                .font(.system(size: manual.expiresAt == nil ? 54 : 40, weight: .semibold, design: .rounded)).monospacedDigit()
                                .contentTransition(.numericText())
                            Text(manual.expiresAt.map { "until \($0.formatted(date: .omitted, time: .shortened))" } ?? "until you stop it")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                            Text("CLICK TO STOP").font(.system(size: 9, weight: .bold)).tracking(1.2).foregroundStyle(accent).padding(.top, 4)
                        } else {
                            Text("BREW").font(.system(size: 42, weight: .bold, design: .rounded)).tracking(2)
                            Text(durationCaption).font(.system(size: 10, weight: .bold)).tracking(1.2).foregroundStyle(accent)
                        }
                    }
                }
                .frame(width: 190, height: 190)
                .contentShape(Circle())
            }
            .buttonStyle(BrewButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(session.batteryBlocked && !running)
            .accessibilityLabel(running ? "Stop your timer" : startTitle)
            .help(running ? "Stop your timer. Tasks below keep your Mac awake on their own." : startTitle)
            if let manual, manual.expiresAt != nil {
                HStack(spacing: 8) {
                    pill("+15 min") { session.addTime(900) }
                    pill("+1 hour") { session.addTime(3600) }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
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
                        Text("today").font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { runtime.onShowDashboard?() }
            .help("Open the Dashboard")
            ForEach(Array(windows), id: \.1.id) { plan, window in
                Button { runtime.onShowUsage?(.overview) } label: {
                    HStack(spacing: 8) {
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
                    .animation(.easeInOut(duration: 0.4), value: value)
            }
            .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 0) {
                Text(value.map { "\(Int($0.rounded()))%" } ?? "–").font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(title).font(.system(size: 9)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The last few sessions that ended: the same events notifications announce.
    private var recentList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recent").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            ForEach(session.history.prefix(3)) { completion in
                HStack(spacing: 8) {
                    Image(systemName: completion.reason == .batteryLow ? "battery.25" : completion.reason == .stopped ? "stop.circle" : "checkmark.circle")
                        .foregroundStyle(accent).frame(width: 14)
                    Text(completion.title).lineLimit(1)
                    Text("· \(completion.reason.label)").foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(completion.endedAt, style: .relative).foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.system(size: 11))
            }
        }
    }
    private var durationCaption: String {
        switch duration {
        case .quarter: "15 MINUTES"
        case .hour: "1 HOUR"
        case .fourHours: "4 HOURS"
        case .indefinite: "UNTIL STOPPED"
        case .custom: "\(customMinutes) MINUTES"
        case .untilTime: "UNTIL \(until.formatted(date: .omitted, time: .shortened).uppercased())"
        }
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
            Text(session.manualSession == nil ? "Keeping your Mac awake" : "Also keeping your Mac awake").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 6) { ForEach(tasks) { TaskRow(lease: $0, session: session) } }
            }
            .frame(maxHeight: min(CGFloat(tasks.count) * 64, 220))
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
            Button { runtime.onShowUsage?(.overview) } label: {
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

/// Presses in a little, like a real button.
struct BrewButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
