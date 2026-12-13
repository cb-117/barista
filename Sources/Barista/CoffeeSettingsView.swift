import AppKit
import BaristaCore
import SwiftUI

struct CoffeeSettingsView: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var session: AwakeSession

    var body: some View {
        Form {
            if let notice = runtime.notice {
                Section {
                    NoticeBanner(text: notice, actionTitle: runtime.noticePane.map { _ in "Open System Settings" },
                                 action: { if let pane = runtime.noticePane { runtime.openSystemSettings(pane) } }) { runtime.notice = nil }
                }
            }
            Section {
                Toggle(isOn: $runtime.clickToToggle) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("One-click mode")
                        Text("Click the menu-bar cup to keep your Mac awake, and click again to stop. The cup fills while it’s on.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Toggle("Launch at login", isOn: Binding(get: { runtime.launchAtLogin }, set: { runtime.setLaunchAtLogin($0) }))
                Toggle("Notify when a session ends", isOn: Binding(get: { runtime.notificationsEnabled }, set: { runtime.setNotifications($0) }))
                Toggle("Weekly usage summary on Mondays", isOn: $runtime.weeklySummary)
                    .help("Last week’s active time, projects, and estimated cost. Click it to open History.")
                Toggle("Limit alerts", isOn: $runtime.limitAlerts)
                    .help("A notification when a Claude or ChatGPT plan limit is on pace to run out early, at 80% and 95%, when it’s used up, and when it resets. Click it to open Usage & Limits.")
                Toggle("Show time remaining in the menu bar", isOn: $runtime.showCountdown)
                Toggle("Global shortcut", isOn: $runtime.shortcutEnabled)
                if runtime.shortcutEnabled {
                    Picker("Shortcut", selection: $runtime.shortcutChoice) {
                        Text("⌃⌥⌘C").tag("controlOptionCommand")
                        Text("⌃⌥C").tag("controlOption")
                        Text("⌃⇧⌘C").tag("controlShiftCommand")
                    }
                }
            } header: { Text("General") } footer: {
                Text(runtime.clickToToggle
                     ? "Option-click the menu-bar cup for the panel. Right-click it for quick timers."
                     : "Option-click the menu-bar cup to toggle. Right-click it for quick timers.")
            }

            Section {
                Toggle("Keep awake on a schedule", isOn: $runtime.schedule.enabled)
                if runtime.schedule.enabled {
                    // Bound by id, not index, so removing a row never leaves a view holding a stale index.
                    ForEach(runtime.schedule.rules) { rule in
                        ScheduleRuleEditor(rule: Binding {
                            runtime.schedule.rules.first { $0.id == rule.id } ?? rule
                        } set: { edited in
                            if let index = runtime.schedule.rules.firstIndex(where: { $0.id == rule.id }) { runtime.schedule.rules[index] = edited }
                        }, canDelete: runtime.schedule.rules.count > 1) {
                            runtime.schedule.rules.removeAll { $0.id == rule.id }
                        }
                    }
                    HStack {
                        Button("Add hours") { runtime.schedule.rules.append(ScheduleRule(days: [7, 1], start: 10 * 60, end: 14 * 60)) }
                        Spacer()
                        if runtime.schedulePausedUntil != nil {
                            Button("Resume now") { runtime.resumeSchedule() }
                        }
                    }
                    Toggle("Keep display on during scheduled hours", isOn: $runtime.schedule.keepDisplayAwake)
                }
            } header: { Text("Schedule") } footer: {
                Text("Uses this Mac’s clock and time zone. Hours that end at or before they start run past midnight. Stop them from the panel to pause until that stretch ends. A schedule doesn’t wake a sleeping Mac, and closing the lid still sleeps it.")
            }

            Section {
                permissionRow("Start at login", status: loginText, needsAttention: runtime.loginStatus == .needsApproval, pane: .loginItems)
                permissionRow("Notifications", status: notificationText,
                              needsAttention: runtime.notificationAuthorization == .denied, pane: .notifications)
                permissionRow("Security", status: "Where you allow Barista the first time you open it", needsAttention: false, pane: .privacySecurity)
            } header: { Text("Permissions") } footer: {
                Text("Each button opens the matching page in System Settings.")
            }

            Section {
                Picker("Stop sessions at", selection: Binding(get: { session.batteryThreshold }, set: { runtime.setBatteryThreshold($0) })) {
                    Text("Never").tag(0)
                    ForEach([10, 15, 20, 30], id: \.self) { Text("\($0)%").tag($0) }
                }
            } header: { Text("Battery") } footer: {
                Text("Only while on battery. Your apps and commands keep running.")
            }

            Section {
                agentRow(.claude)
                agentRow(.codex)
                agentRow(.cursor)
                agentRow(.copilot)
                agentRow(.grok)
                Toggle(isOn: $runtime.claudeAccountLimits) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show Claude plan limits from your Claude account")
                        Text("Uses Claude Code’s saved login, read-only, to ask Anthropic for your limits every few minutes. Barista never changes, stores, or shares the login.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Toggle(isOn: $runtime.codexAccountLimits) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show ChatGPT plan limits from your ChatGPT account")
                        Text("Uses Codex’s saved login, read-only, to ask ChatGPT for your limits every few minutes. Barista never changes, stores, or shares the login.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(WatchedApp.all.filter(\.isInstalled), id: \.id) { app in
                    Toggle(isOn: Binding(get: { runtime.watches(app) }, set: { runtime.setWatches(app, $0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app == .cowork ? "Claude app (Cowork)" : "ChatGPT app")
                            Text(app == .cowork
                                 ? "Awake while Cowork, or anything else in the Claude app, is working."
                                 : "Awake while the ChatGPT app is working, including tasks it runs on this Mac.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Toggle("Allow local CLI and MCP access", isOn: $runtime.agentAccess)
                HStack {
                    Button("Copy CLI path") { runtime.copy(runtime.cliPath, message: "CLI path copied. Run it with help to see commands.") }
                    Button("Copy MCP setup") { runtime.copy(runtime.mcpConfiguration, message: "MCP setup copied. Paste it into your agent’s MCP settings.") }
                    Spacer()
                    if let guide = Bundle.main.url(forResource: "AgentGuide", withExtension: "md") {
                        Button("Agent guide") { NSWorkspace.shared.open(guide) }.buttonStyle(.link)
                    }
                }
            } header: { Text("Agents") } footer: {
                Text("Everything stays on this Mac. No network port or account. Codex asks you to trust new hooks once: type /hooks in Codex. The Claude and ChatGPT apps have no hooks, so Barista watches how busy they are and keeps the Mac awake until they’ve been quiet for 5 minutes.")
            }

            Section {
                Button("Open Usage & Limits…") { runtime.onShowUsage?(.overview) }
            } header: { Text("Usage & limits") } footer: {
                Text("Your Claude and ChatGPT plan limits, and tokens per agent, in one window.")
            }
            Section {
                Toggle("Install updates automatically after 24 hours", isOn: $runtime.checksForUpdates)
                Toggle(isOn: $runtime.shareActiveCount) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Help count active users")
                        Text("Once a day, tells baristatime.app that a copy of Barista is running: its version, that it’s a Mac, and whether it’s the first time today, this week, and this month. No ID, and nothing about you or your usage.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    Button("Check now") { runtime.checkForUpdates(userInitiated: true) }
                        .disabled(runtime.isCheckingForUpdates)
                    if let status = runtime.updateStatus {
                        Text(status).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link("What’s new", destination: URL(string: "https://github.com/cb-117/barista/blob/main/CHANGELOG.md")!)
                    if let update = runtime.availableUpdate {
                        Button(runtime.canInstallUpdate ? "Update to \(update.version)" : "Download \(update.version)") { runtime.installUpdate() }
                            .disabled(runtime.isInstallingUpdate)
                    }
                }
            } header: { Text("Updates") } footer: {
                Text("Barista checks GitHub daily. After a release has been available for 24 hours, Barista verifies the update and relaunches with your awake sessions. Choose Update to install sooner. While this is on, Barista also refreshes model prices for cost estimates daily.")
            }

            Section {
                HStack(spacing: 10) {
                    Button { NSWorkspace.shared.open(BaristaVersion.repoPage) } label: {
                        Label("Star on GitHub", systemImage: "star")
                    }
                    Button { NSWorkspace.shared.open(BaristaVersion.supportPage) } label: {
                        Label("Buy Me a Coffee", systemImage: "cup.and.saucer")
                    }
                }
            } header: { Text("Support Barista") } footer: {
                Text("Barista is free and open source. A star helps other people find it, and a coffee keeps it brewing.")
            }

            Section {
                if session.history.isEmpty {
                    Text("Nothing yet").foregroundStyle(.secondary)
                }
                ForEach(session.history.prefix(8)) { completion in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(completion.title).lineLimit(1)
                            Text(completion.reason.label).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(completion.endedAt, style: .relative).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                HStack {
                    Text("Recent")
                    Spacer()
                    if !session.history.isEmpty { Button("Clear") { session.clearHistory() }.buttonStyle(.link) }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Barista \(BaristaVersion.current) · Running from \(Bundle.main.bundleURL.resolvingSymlinksInPath().path)")
                        .textSelection(.enabled)
                    Text("Prevents idle sleep. Closing the lid or choosing Sleep still sleeps your Mac.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { runtime.refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in runtime.refreshPermissions() }
        .frame(minWidth: 460, maxWidth: .infinity, minHeight: 400, maxHeight: .infinity)
        .tint(CoffeeTheme.accent)
        .onAppear { runtime.refreshAgentStatus() }
    }

    private func agentRow(_ agent: HookAgent) -> some View {
        let status = runtime.status(of: agent)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(agent == .codex ? "ChatGPT Codex" : agent.displayName)
                Text(agentDetail(agent, status)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            switch status {
            case .connected:
                Button("Disconnect") { runtime.setConnected(agent, false) }
            case .moved:
                Button("Repair") { runtime.setConnected(agent, true) }
            case .disconnected, .notFound:
                Button("Connect") { runtime.setConnected(agent, true) }
                    .disabled(status == .notFound)
            }
        }
    }
    private func agentDetail(_ agent: HookAgent, _ status: AgentStatus) -> String {
        switch (agent, status) {
        case (.claude, .connected): "Awake while Claude works, then lets your Mac sleep."
        case (.codex, .connected): "Awake while Codex works. If it isn’t, type /hooks in Codex and trust Barista’s hooks."
        case (_, .moved): "The connection is incomplete or points to an older copy. Reconnect to repair it."
        case (.claude, .disconnected): "Adds hooks to ~/.claude/settings.json. No MCP setup needed."
        case (.codex, .disconnected): "Adds hooks to ~/.codex/hooks.json for Codex in ChatGPT and the Codex CLI."
        case (.cursor, .connected): "Awake while Cursor’s agent works, and its turns appear under Usage."
        case (.cursor, .disconnected): "Adds hooks to ~/.cursor/hooks.json. Cursor picks them up on its own."
        case (.cursor, .notFound): "Cursor isn’t set up for this user."
        case (.copilot, .connected), (.grok, .connected): "Keeps your Mac awake during CLI tasks. No prompt text is saved."
        case (.copilot, .disconnected), (.grok, .disconnected): "Adds lifecycle hooks to \(agent.defaultSettingsURL.path)."
        case (.copilot, .notFound), (.grok, .notFound): "\(agent.displayName) isn’t set up for this user."
        case (.claude, .notFound): "Claude Code isn’t installed for this user."
        case (.codex, .notFound): "Codex isn’t set up for this user. Open Codex in ChatGPT once, then connect."
        }
    }

    private var loginText: String {
        switch runtime.loginStatus {
        case .on: "On"
        case .needsApproval: "Needs your approval in Login Items"
        case .off: "Off"
        }
    }
    private var notificationText: String {
        switch runtime.notificationAuthorization {
        case .authorized, .provisional, .ephemeral: "Allowed"
        case .denied: "Turned off in System Settings"
        default: "Not asked yet. Turn on “Notify when a session ends” above."
        }
    }
    private func permissionRow(_ title: String, status: String, needsAttention: Bool, pane: SystemSettingsPane) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(status).font(.caption).foregroundStyle(needsAttention ? CoffeeTheme.accent : .secondary)
            }
            Spacer()
            Button(pane.title) { runtime.openSystemSettings(pane) }
        }
    }
}

/// One stretch of scheduled hours: which days, from when, until when.
struct ScheduleRuleEditor: View {
    @Binding var rule: ScheduleRule
    let canDelete: Bool
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ForEach(weekOrder, id: \.self) { day in
                    let on = rule.days.contains(day)
                    Button {
                        if on { rule.days.remove(day) } else { rule.days.insert(day) }
                    } label: {
                        Text(Calendar.current.veryShortWeekdaySymbols[day - 1])
                            .font(.system(size: 11, weight: on ? .semibold : .regular))
                            .frame(width: 26, height: 24)
                            .foregroundStyle(on ? Color.white : Color.primary)
                            .background(on ? CoffeeTheme.accent : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer()
                if canDelete {
                    Button(action: delete) { Image(systemName: "trash") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Remove these hours").accessibilityLabel("Remove these hours")
                }
            }
            HStack {
                Menu("Preset") {
                    ForEach(ScheduleRule.presets, id: \.name) { preset in
                        Button(preset.name) {
                            let hours = preset.rules[0]
                            rule = ScheduleRule(id: rule.id, days: hours.days, start: hours.start, end: hours.end)
                        }
                    }
                }.fixedSize()
                DatePicker("From", selection: time($rule.start), displayedComponents: .hourAndMinute)
                DatePicker("to", selection: time($rule.end), displayedComponents: .hourAndMinute)
            }
            .controlSize(.small)
            Text(rule.days.isEmpty ? "Choose at least one day." : rule.description())
                .font(.caption).foregroundStyle(rule.days.isEmpty ? CoffeeTheme.accent : .secondary)
        }
        .padding(.vertical, 2)
    }

    private var weekOrder: [Int] {
        let first = Calendar.current.firstWeekday
        return (0..<7).map { (first - 1 + $0) % 7 + 1 }
    }
    /// Minutes after midnight, edited as a time of day.
    private func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date()
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}
