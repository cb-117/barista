import AppKit
import BaristaCore
import SwiftUI

/// A toggle with a one-line explanation under it.
struct DescribedToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: General

struct GeneralPage: View {
    @ObservedObject var runtime: AppRuntime
    var body: some View {
        Section {
            DescribedToggle(title: "One-click mode",
                            detail: "Click the menu-bar cup to keep your Mac awake, and click again to stop. The cup fills while it’s on.",
                            isOn: $runtime.clickToToggle)
            if runtime.showCountdown {
                Picker("Beside the cup", selection: $runtime.menuDetail) {
                    Text("Time or task count").tag("time")
                    Text("Active agents").tag("agents")
                    Text("Highest plan usage").tag("capacity")
                    Text("Timer, agents and usage").tag("combined")
                }
            }
            DescribedToggle(title: "Show details in the menu bar",
                            detail: "Next to the cup while your own timer runs, or how many tasks are keeping your Mac awake.",
                            isOn: $runtime.showCountdown)
        } header: { Text("Menu bar") } footer: {
            FooterText(runtime.clickToToggle
                 ? "Press and hold the cup (or Option-click) for the panel. Right-click for quick timers. With the global shortcut on, the same keys with B open the panel and with D open the full app."
                 : "Click the cup for the panel. Press and hold it (or Option-click) to turn keeping awake on or off. Right-click for quick timers. With the global shortcut on, the same keys with B open the panel and with D open the full app.")
        }
        Section("Privacy") {
            DescribedToggle(title: "Privacy Mode", detail: "Hide projects, accounts, task titles and prompts while sharing your screen.", isOn: $runtime.privacyMode)
        }
        Section("Appearance") {
            Picker("Appearance", selection: $runtime.appearance) {
                Label("System", systemImage: "circle.lefthalf.filled").tag("system")
                Label("Light", systemImage: "sun.max").tag("light")
                Label("Dark", systemImage: "moon").tag("dark")
            }
            .pickerStyle(.segmented)
        }
        Section("Keyboard") {
            Toggle("Global shortcut", isOn: $runtime.shortcutEnabled)
            if runtime.shortcutEnabled {
                Picker("Shortcut", selection: $runtime.shortcutChoice) {
                    Text("⌃⌥⌘C").tag("controlOptionCommand")
                    Text("⌃⌥C").tag("controlOption")
                    Text("⌃⇧⌘C").tag("controlShiftCommand")
                }
            }
        }
        Section("Startup") {
            Toggle("Open Barista at login", isOn: Binding(get: { runtime.launchAtLogin }, set: { runtime.setLaunchAtLogin($0) }))
            PermissionRow(runtime: runtime, title: "Login item", status: loginText,
                          needsAttention: runtime.loginStatus == .needsApproval, pane: .loginItems)
        }
    }
    private var loginText: String {
        switch runtime.loginStatus {
        case .on: "On"
        case .needsApproval: "Needs your approval in Login Items"
        case .off: "Off"
        }
    }
}

// MARK: Agents

struct AgentsPage: View {
    @State private var policy = MCPPermissions.load()
    @State private var policyFailure = false
    @ObservedObject var runtime: AppRuntime
    var body: some View {
        let connectable = HookAgent.supported.filter { [.disconnected, .moved].contains(runtime.status(of: $0)) }
        Section {
            ForEach(HookAgent.supported, id: \.self) { AgentCard(runtime: runtime, agent: $0) }
        } header: {
            HStack {
                Text("Coding agents")
                Spacer()
                if !connectable.isEmpty {
                    Button(connectable.count == 1 ? "Connect \(connectable[0].displayName)" : "Connect all") {
                        for agent in connectable { runtime.setConnected(agent, true) }
                    }
                    .controlSize(.small)
                }
            }
        } footer: {
            FooterText("Barista adds small hooks to each agent’s settings. Your Mac stays awake while the agent works and can sleep once it’s done. Everything stays on this Mac.")
        }
        Section {
            AccountCard(runtime: runtime, plan: .claude)
            AccountCard(runtime: runtime, plan: .codex)
        } header: { Text("Accounts") } footer: {
            FooterText("Hover to see the signed-in account. Click its label to set a nickname on this Mac. ChatGPT uses a separate profile unless you follow Codex.")
        }
        Section {
            ForEach(WatchedApp.all.filter(\.isInstalled), id: \.id) { app in
                AccountBadge(runtime: runtime, profile: app == .cowork ? .claudeApp : .chatGPTApp)
                DescribedToggle(title: app == .cowork ? "Claude app (Cowork)" : "ChatGPT app",
                                detail: app == .cowork
                                    ? "Awake while Cowork, or anything else in the Claude app, is working."
                                    : "Awake while the ChatGPT app is working, including tasks it runs on this Mac.",
                                isOn: Binding(get: { runtime.watches(app) }, set: { runtime.setWatches(app, $0) }))
            }
            if WatchedApp.all.allSatisfy({ !$0.isInstalled }) {
                Text("Neither the Claude app nor the ChatGPT app is installed.").foregroundStyle(.secondary)
            }
        } header: { Text("Desktop apps") } footer: {
            FooterText("These apps have no hooks, so Barista watches how busy they are and keeps your Mac awake until they’ve been quiet for 5 minutes.")
        }
        Section {
            DescribedToggle(title: "Allow local CLI and MCP access",
                            detail: "Lets the barista command and MCP server on this Mac start and stop sessions. No network port.",
                            isOn: $runtime.agentAccess)
            HStack {
                Button("Copy CLI path") { runtime.copy(runtime.cliPath, message: "CLI path copied. Run it with help to see commands.") }
                Button("Copy MCP setup") { runtime.copy(runtime.mcpConfiguration, message: "MCP setup copied. Paste it into your agent’s MCP settings.") }
                Spacer()
                if let guide = Bundle.main.url(forResource: "AgentGuide", withExtension: "md") {
                    Button("Agent guide") { NSWorkspace.shared.open(guide) }.buttonStyle(.link)
                }
            }
        } header: { Text("Other agents and scripts") }
        Section("MCP permissions") {
            Toggle("System health", isOn: $policy.system)
            Toggle("Usage, limits and projects", isOn: $policy.usage)
            Toggle("Read prompt text", isOn: $policy.prompts)
            Toggle("Manage the client’s own sessions", isOn: $policy.sessionControl)
            if policyFailure { Text("Could not save permissions. Previous settings restored.").foregroundStyle(.red) }
            FooterText("Applies to all local MCP clients. When prompt access is enabled, a client can send prompt text to its model provider.")
        }
        .disabled(!runtime.agentAccess)
        .onChange(of: policy) { value in
            guard value != MCPPermissions.load() else { return }
            do { try value.save(); policyFailure = false }
            catch { policyFailure = true; policy = MCPPermissions.load() }
        }
    }
}

/// One coding agent: what it is, whether it's connected, the one button that matters, and its plan limits.
private struct AgentCard: View {
    @ObservedObject var runtime: AppRuntime
    let agent: HookAgent

    var body: some View {
        let status = runtime.status(of: agent)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Group {
                    if VendorLogo.image(VendorLogo.vendor(agent), dark: false) != nil {
                        VendorLogo(vendor: VendorLogo.vendor(agent), fallback: symbol, size: 20)
                            .frame(width: 32, height: 32)
                            .background(.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(.primary.opacity(0.1)))
                    } else {
                        Image(systemName: symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(tint.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.headline)
                    StatusPill(status: status)
                }
                if let profile = AccountProfile.cli(agent) {
                    AccountBadge(runtime: runtime, profile: profile)
                }
                Spacer()
                switch status {
                case .connected:
                    Menu("Connected") {
                        Button("Reconnect") { runtime.setConnected(agent, true) }
                        Button("Show settings file") { NSWorkspace.shared.activateFileViewerSelecting([agent.defaultSettingsURL]) }
                        Divider()
                        Button("Disconnect", role: .destructive) { runtime.setConnected(agent, false) }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                case .moved:
                    Button("Repair") { runtime.setConnected(agent, true) }.buttonStyle(.borderedProminent)
                case .disconnected:
                    Button("Connect") { runtime.setConnected(agent, true) }.buttonStyle(.borderedProminent)
                case .notFound:
                    Text("Not installed").font(.caption).foregroundStyle(.secondary)
                }
            }
            ConnectionInspector(runtime: runtime, agent: agent)
            Text(detail(status)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if agent == .codex, status == .connected {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                    Text("Codex asks once: type /hooks in Codex and trust Barista’s hooks.").font(.caption)
                    Button("Copy /hooks") { runtime.copy("/hooks", message: "Copied. Paste it into Codex.") }
                        .buttonStyle(.link).font(.caption)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var name: String { agent.displayName }
    private var symbol: String {
        switch agent {
        case .claude: "asterisk"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .cursor: "cursorarrow.rays"
        case .copilot: "airplane"
        case .grok: "bolt.fill"
        }
    }
    private var tint: Color {
        switch agent {
        case .claude: Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex: .black
        case .cursor: .indigo
        case .copilot: Color(red: 0.13, green: 0.16, blue: 0.2)
        case .grok: Color(white: 0.25)
        }
    }
    private func detail(_ status: AgentStatus) -> String {
        switch (agent, status) {
        case (.claude, .connected): "Keeps your Mac awake while Claude works, then lets it sleep. Also adds Barista to Claude Code’s status line for your limits."
        case (.codex, .connected): "Keeps your Mac awake while Codex works in ChatGPT or the Codex CLI."
        case (.cursor, .connected): "Keeps your Mac awake while Cursor’s agent works. Its turns appear under Usage."
        case (_, .moved): "The connection points to an older copy of Barista or is incomplete. Repair fixes it."
        case (.claude, .disconnected): "Adds hooks to ~/.claude/settings.json. No MCP setup needed."
        case (.codex, .disconnected): "Adds hooks to ~/.codex/hooks.json."
        case (.cursor, .disconnected): "Adds hooks to ~/.cursor/hooks.json. Cursor picks them up on its own."
        case (.claude, .notFound): "Install Claude Code and run it once, then connect here."
        case (.codex, .notFound): "Open Codex in ChatGPT or run the Codex CLI once, then connect here."
        case (.cursor, .notFound): "Install Cursor and open it once, then connect here."
        case (.copilot, .connected): "Keeps your Mac awake while GitHub Copilot CLI works."
        case (.copilot, .disconnected): "Adds ~/.copilot/hooks/barista.json. Copilot CLI loads it on its next session."
        case (.copilot, .notFound): "Install GitHub Copilot CLI and run it once, then connect here."
        case (.grok, .connected): "Keeps your Mac awake while Grok Build works. Barista ignores Grok’s copy of Claude’s hooks, so nothing counts twice."
        case (.grok, .disconnected): "Adds ~/.grok/hooks/barista.json. Grok Build trusts your own hooks folder."
        case (.grok, .notFound): "Install Grok Build and run it once, then connect here."
        }
    }
}

private struct StatusPill: View {
    let status: AgentStatus
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
    private var color: Color {
        switch status {
        case .connected: .green
        case .moved: .orange
        case .disconnected: .secondary
        case .notFound: .secondary.opacity(0.4)
        }
    }
    private var text: String {
        switch status {
        case .connected: "Connected"
        case .moved: "Needs repair"
        case .disconnected: "Not connected"
        case .notFound: "Not found on this Mac"
        }
    }
}

// MARK: Schedule

struct SchedulePage: View {
    @ObservedObject var runtime: AppRuntime
    var body: some View {
        Section {
            Toggle("Keep awake on a schedule", isOn: $runtime.schedule.enabled)
        } footer: {
            FooterText("Uses this Mac’s clock and time zone. A schedule doesn’t wake a sleeping Mac, and closing the lid still sleeps it.")
        }
        Section("Quick start") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                ForEach(ScheduleRule.presets, id: \.name) { preset in
                    Button {
                        runtime.schedule.rules = preset.rules.map { ScheduleRule(days: $0.days, start: $0.start, end: $0.end) }
                        runtime.schedule.enabled = true
                    } label: {
                        Text(preset.name).frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                }
            }
        }
        if runtime.schedule.enabled {
            Section {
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
            } header: { Text("Hours") } footer: {
                FooterText("Hours that end at or before they start run past midnight. Stop them from the panel to pause until that stretch ends.")
            }
            Section {
                Toggle("Keep display on during scheduled hours", isOn: $runtime.schedule.keepDisplayAwake)
            }
        }
    }
}

// MARK: Notifications

struct NotificationsPage: View {
    @ObservedObject var runtime: AppRuntime
    @AppStorage("notifyAgentEnds") private var notifyAgentEnds = true
    @AppStorage("timerWarnings") private var timerWarnings = false
    @AppStorage("workloadAlerts") private var workloadAlerts = false
    @AppStorage("alertSound") private var alertSound = true
    @AppStorage("agentWarningCount") private var threshold = 5
    @AppStorage("muteUntil") private var muteUntil = 0.0
    @AppStorage("focusMode") private var focus = false
    @AppStorage("quietEnabled") private var quiet = false
    @AppStorage("quietStart") private var start = 22
    @AppStorage("quietEnd") private var end = 7
    var body: some View {
        Section {
            PermissionRow(runtime: runtime, title: "Notification access", status: notificationText,
                          needsAttention: runtime.notificationAuthorization == .denied, pane: .notifications)
            TimelineView(.periodic(from: .now, by: 15)) { context in
                let until = Date(timeIntervalSince1970: muteUntil)
                HStack {
                    Label(until > context.date ? "Muted until \(until.formatted(date: .omitted, time: .shortened))" :
                            runtime.muted ? "Focus or quiet hours active" : "Routine alerts",
                          systemImage: runtime.muted ? "bell.slash" : "bell")
                    Spacer()
                    if until > context.date {
                        Button("Resume") { muteUntil = 0 }
                    } else {
                        Button("Mute for 1 hour") { muteUntil = context.date.addingTimeInterval(3600).timeIntervalSince1970 }
                    }
                }
            }
        }
        Section("Sessions") {
            DescribedToggle(title: "Session finished",
                            detail: "When a timer, agent or command finishes, or battery protection stops a session.",
                            isOn: Binding(get: { runtime.notificationsEnabled }, set: { runtime.setNotifications($0) }))
            if runtime.notificationsEnabled {
                Toggle("Include completed agent tasks", isOn: $notifyAgentEnds)
                Toggle("Sound when a session ends", isOn: $alertSound)
                Toggle("Remind me five minutes before a timer ends", isOn: $timerWarnings)
                Toggle("Warn about heat, usage spikes and busy agents", isOn: $workloadAlerts)
                if workloadAlerts { Stepper("Notify at \(threshold) concurrent agents", value: $threshold, in: 1...24) }
            }
        }.workspaceChange(runtime.notificationsEnabled).workspaceChange(workloadAlerts)
        Section("Usage") {
            DescribedToggle(title: "Plan limits",
                            detail: "Early forecasts, 80% and 95% usage, exhaustion and resets.",
                            isOn: $runtime.limitAlerts)
            DescribedToggle(title: "Monday summary",
                            detail: "Last week’s active time, projects and estimated API cost.",
                            isOn: $runtime.weeklySummary)
        }
        Section {
            Toggle("Mute routine alerts while keeping awake", isOn: $focus)
            Toggle("Quiet hours", isOn: $quiet)
            if quiet {
                HStack {
                    Picker("From", selection: $start) {
                        ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)) }
                    }
                    Picker("Until", selection: $end) {
                        ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)) }
                    }
                }
                if start == end { Text("Select different hours to silence alerts.").font(.caption) }
            }
        } header: { Text("Focus") } footer: {
            FooterText("Battery protection can still notify you when session alerts are enabled.")
        }.workspaceChange(quiet)
    }
    private var notificationText: String {
        switch runtime.notificationAuthorization {
        case .authorized, .provisional, .ephemeral: "Allowed"
        case .denied: "Turned off in System Settings"
        default: "Enable an alert to request permission."
        }
    }
}

// MARK: Battery

struct BatteryPage: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var session: AwakeSession
    var body: some View {
        Section {
            Picker("Stop keeping awake at", selection: Binding(get: { session.batteryThreshold }, set: { runtime.setBatteryThreshold($0) })) {
                Text("Never").tag(0)
                ForEach([10, 15, 20, 30], id: \.self) { Text("\($0)%").tag($0) }
            }
        } footer: {
            FooterText("Only while on battery. Your apps and commands keep running; Barista just lets your Mac sleep again.")
        }
    }
}

// MARK: Updates

struct UpdatesPage: View {
    @ObservedObject var runtime: AppRuntime
    var body: some View {
        Section {
            DescribedToggle(title: "Install updates automatically",
                            detail: "After a release has been out for 24 hours, Barista verifies it and relaunches with your sessions still running. Also refreshes model prices daily.",
                            isOn: $runtime.checksForUpdates)
            HStack {
                Button("Check now") { runtime.checkForUpdates(userInitiated: true) }
                    .disabled(runtime.isCheckingForUpdates)
                if let status = runtime.updateStatus {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let update = runtime.availableUpdate {
                    Button(runtime.canInstallUpdate ? "Update to \(update.version)" : "Download \(update.version)") { runtime.installUpdate() }
                        .buttonStyle(.borderedProminent)
                        .disabled(runtime.isInstallingUpdate)
                }
            }
            Link("What’s new", destination: URL(string: "https://github.com/cb-117/barista/blob/main/CHANGELOG.md")!)
        }
        Section {
            DescribedToggle(title: "Help count active users",
                            detail: "Once a day, tells baristatime.app that a copy of Barista is running: its version, that it’s a Mac, and whether it’s the first time today, this week, and this month. No ID, and nothing about you or your usage.",
                            isOn: $runtime.shareActiveCount)
        }
    }
}

// MARK: About

struct AboutPage: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var session: AwakeSession
    var body: some View {
        Section {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Barista").font(.title2.weight(.semibold))
                    Text("Version \(BaristaVersion.current)").foregroundStyle(.secondary)
                    Text("Prevents idle sleep. Closing the lid or choosing Sleep still sleeps your Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10) {
                Button { NSWorkspace.shared.open(BaristaVersion.repoPage) } label: { Label("Star on GitHub", systemImage: "star") }
                Button { NSWorkspace.shared.open(BaristaVersion.supportPage) } label: { Label("Buy Me a Coffee", systemImage: "cup.and.saucer") }
            }
        } footer: {
            FooterText("Running from \(Bundle.main.bundleURL.resolvingSymlinksInPath().path)").textSelection(.enabled)
        }
        Section {
            PermissionRow(runtime: runtime, title: "Security", status: "Where you allow Barista the first time you open it",
                          needsAttention: false, pane: .privacySecurity)
        }
        Section {
            if session.history.isEmpty {
                Text("Nothing yet").foregroundStyle(.secondary)
            }
            ForEach(session.history.prefix(8)) { completion in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(runtime.privacyMode ? "Private session" : completion.title).lineLimit(1)
                        Text(completion.reason.label).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(completion.endedAt, style: .relative).font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            HStack {
                Text("Recent sessions")
                Spacer()
                if !session.history.isEmpty { Button("Clear") { session.clearHistory() }.buttonStyle(.link) }
            }
        }
    }
}

/// A status line with a button to the matching page in System Settings.
struct PermissionRow: View {
    @ObservedObject var runtime: AppRuntime
    let title: String
    let status: String
    let needsAttention: Bool
    let pane: SystemSettingsPane
    var body: some View {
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

/// Section footer text, left-aligned like System Settings.
struct FooterText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A signed-in plan: Claude (through Claude Code's login) or ChatGPT (through Codex's login).
private struct AccountCard: View {
    @ObservedObject var runtime: AppRuntime
    let plan: UsageAgent
    @AppStorage("automaticProfileRefresh") private var automaticProfileRefresh = false
    @State private var signingIn = false
    @State private var status: String?

    var body: some View {
        let limits = runtime.usage?.limits.first { $0.agent == plan }
        let claude = plan == .claude
        let enabled = claude ? runtime.claudeAccountLimits : runtime.codexAccountLimits
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VendorLogo(vendor: VendorLogo.vendor(plan), fallback: claude ? "asterisk" : "bubble.left.and.text.bubble.right", size: 18)
                Text(claude ? "Claude" : "ChatGPT").font(.headline)
                AccountBadge(runtime: runtime, profile: claude ? .claude : runtime.followCodex ? .codex : .chatGPT)
                    .id(claude ? "claude" : runtime.followCodex ? "codex" : "chatgpt")
                Spacer()
                if let source = limits?.source, let date = limits?.observedAt {
                    Text("\(source) · \(date.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                }
            }
            if claude {
                Toggle("Show limits reported by Claude Code", isOn: $runtime.claudeAccountLimits)
                HStack {
                    Button("Sign in with Claude Code…") { login() }.disabled(signingIn)
                    if ClaudeStatusLine.status() == .notConnected {
                        Button("Connect status line") { runtime.addClaudeStatusLine() }
                    }
                    Button("Refresh") { runtime.refreshUsage(force: true) }
                }
                if let status { Text(status).font(.caption) }
                Text("Sign-in changes Claude Code’s account. Limits update after its next response.").font(.caption).foregroundStyle(.secondary)
            } else {
                Toggle("Follow my existing Codex account", isOn: $runtime.followCodex)
                    .disabled(runtime.isFetchingCodexLimits)
                HStack {
                    if !runtime.followCodex && !runtime.hasSeparateProfile {
                        Button("Sign in with ChatGPT…") { runtime.fetchCodexAccountLimits(force: true, action: .login) }
                    }
                    if runtime.hasSeparateProfile || (!runtime.followCodex && enabled) {
                        Button("Sign out of Barista profile") { runtime.fetchCodexAccountLimits(force: true, action: .logout) }
                    }
                    Button("Refresh") { runtime.fetchCodexAccountLimits(force: true) }.disabled(!enabled)
                    if runtime.isFetchingCodexLimits { ProgressView().controlSize(.small) }
                }
                if enabled {
                    Toggle("Refresh account limits in the background", isOn: $automaticProfileRefresh)
                        .help("Checks about every five minutes. Your provider may ask to unlock stored credentials.")
                }
                if let message = runtime.accountMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
                Text("Local Codex activity is tracked separately. Disconnecting a profile keeps your original Codex login intact.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(!claude && runtime.isFetchingCodexLimits)
        .padding(.vertical, 5)
    }
    private func login() {
        guard let binary = ProviderSession.executable("claude") else {
            status = "Install Claude Code, then use its /login command."
            return
        }
        signingIn = true
        status = "Complete sign-in in Claude Code’s browser window."
        let process = Process()
        process.executableURL = binary
        process.arguments = ["auth", "login"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            Task {
                for _ in 0..<180 where process.isRunning { try? await Task.sleep(for: .seconds(1)) }
                if process.isRunning { process.terminate() }
                signingIn = false
                if !process.isRunning && process.terminationStatus == 0 {
                    status = "Claude Code signed in."
                    runtime.claudeAccountLimits = true
                } else { status = "Sign-in did not finish. Use /login in Claude Code." }
            }
        } catch { signingIn = false; status = "Could not open Claude Code." }
    }
}
