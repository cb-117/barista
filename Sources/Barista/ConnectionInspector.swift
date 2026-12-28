import BaristaCore
import SwiftUI

struct ConnectionInspector: View {
    @ObservedObject var runtime: AppRuntime
    let agent: HookAgent
    @State private var registration = MCPConfig.Status.missing
    @State private var testing = false
    @State private var result: String?
    @State private var version: String?
    @State private var checked: Date?
    @State private var expanded = false
    @State private var savePrompts = false
    @State private var confirmClear = false

    private var executable: URL? {
        // Grok Build's older CLI keeps its Cursor name.
        ProviderSession.executable(agent.rawValue) ?? (agent == .grok ? ProviderSession.executable("cursor-agent") : nil)
    }
    private var usage: AgentUsage? {
        runtime.usage?.periods.first { $0.period == .today }?.agents.first { $0.agent.rawValue == agent.rawValue }
    }
    private var lastTestKey: String { "lastMCPTest." + agent.rawValue }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 9) {
                Toggle("Save new prompts locally", isOn: Binding(get: { savePrompts }, set: { value in
                    do {
                        try PromptLog.configure(agent, enabled: value)
                        savePrompts = value
                    } catch { result = "Could not update prompt settings." }
                }))
                .onAppear { savePrompts = PromptLog.enabled(agent) }
                .help("Off by default. Applies to connected hooks. MCP access is controlled separately.")
                // The Prompts page, with its own Clear button, needs macOS 14.
                if #unavailable(macOS 14.0) {
                    Button("Clear all saved prompts…", role: .destructive) { confirmClear = true }
                        .confirmationDialog("Delete all prompts saved by Barista?", isPresented: $confirmClear, titleVisibility: .visible) {
                            Button("Delete saved prompts", role: .destructive) {
                                result = PromptLog.clearSaved() ? "Deleted the prompts Barista saved." : "Could not delete saved prompts."
                            }
                        } message: { Text("This cannot be undone. Claude Code and Codex logs will remain on disk.") }
                }
                if let executable {
                    if !runtime.privacyMode { Text(executable.path).textSelection(.enabled).lineLimit(2) }
                    if let version { Text(version) }
                } else { Text("Executable unavailable on the app’s search path.") }
                Text("Hooks · \(agent.events.count) supported events. Trust is managed by \(agent.displayName).")
                if let usage {
                    Text("Today · \(usage.totals.sessions) sessions · \(UsageReport.formatTokens(usage.totals.totalTokens)) tokens · \(UsageReport.formatCost(usage.totals.estimatedCost)) API estimate")
                } else { Text("No usage reported today.") }
                if registration != .unsupported {
                    HStack {
                        if registration == .connected {
                            Button("Reconnect MCP") { change(true) }
                            Button("Disconnect MCP", role: .destructive) { change(false) }
                        } else {
                            Button(registration == .stale ? "Repair MCP" : "Connect MCP") { change(true) }
                        }
                        Button("Test") { test() }.disabled(testing)
                        if testing { ProgressView().controlSize(.small) }
                    }
                    if let checked { Text("Last local handshake · \(checked.formatted())") }
                }
                if let result { Text(result).fixedSize(horizontal: false, vertical: true) }
            }
            .font(.caption).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
        } label: {
            HStack {
                Text("Hooks").fontWeight(.medium)
                Text("MCP · \(registration == .connected ? "registered" : registration.rawValue)")
                Text(usage == nil ? "Usage unavailable" : "Usage available")
            }.font(.caption).foregroundStyle(.secondary)
        }
        .onAppear {
            refresh()
            checked = UserDefaults.standard.object(forKey: lastTestKey) as? Date
        }
    }
    private func refresh() {
        registration = MCPConfig.status(agent, cliPath: runtime.cliPath)
    }
    private func change(_ connect: Bool) {
        do {
            if connect { try MCPConfig.install(agent, cliPath: runtime.cliPath) }
            else { try MCPConfig.uninstall(agent) }
            result = "Restart \(agent.displayName) to apply changes."
            checked = nil
            UserDefaults.standard.removeObject(forKey: lastTestKey)
        } catch { result = error.localizedDescription }
        refresh()
    }
    private func test() {
        testing = true
        runtime.refreshAgentStatus()
        refresh()
        let cli = URL(fileURLWithPath: runtime.cliPath)
        let binary = executable
        Task {
            let (success, info) = await Task.detached(priority: .userInitiated) {
                var version: String?
                if let binary, let process = try? ProviderSession(executable: binary, arguments: ["--version"], timeout: 3) {
                    defer { process.close() }
                    if let data = try? process.line(), let line = String(data: data, encoding: .utf8) {
                        version = line.firstMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/).map { String($0.0) }
                    }
                }
                return ((try? ProviderSession.testMCP(cli: cli)) != nil, version)
            }.value
            testing = false
            version = info
            if success {
                checked = Date()
                UserDefaults.standard.set(checked, forKey: lastTestKey)
                result = "Local MCP server responded. Verify trust and reload the configuration in your agent."
            } else { result = "Local handshake failed. Check agent access and the bundled CLI." }
        }
    }
}
