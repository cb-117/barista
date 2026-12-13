import AppKit
import BaristaCore
import SwiftUI

/// Every prompt you sent your agents in the last 30 days: Claude Code and Codex from their own logs, and
/// Cursor, GitHub Copilot, and Grok Build from Barista's hooks when saving is on. All on this Mac.
@available(macOS 14.0, *)
struct PromptsView: View {
    @State private var prompts: [Prompt] = []
    @State private var loading = true
    @State private var search = ""
    @State private var agent: String?
    @State private var sort = [KeyPathComparator(\Prompt.date, order: .reverse)]
    @State private var selection = Set<Prompt.ID>()
    @State private var savesPrompts = PromptLog.savesPrompts
    @SceneStorage("promptColumns") private var columns: TableColumnCustomization<Prompt>

    private static let agents = ["claude", "codex", "cursor", "copilot", "grok"]

    private var shown: [Prompt] {
        prompts.filter { prompt in
            (agent == nil || prompt.agent == agent)
                && (search.isEmpty || prompt.text.localizedCaseInsensitiveContains(search) || (prompt.project ?? "").localizedCaseInsensitiveContains(search))
        }
        .sorted(using: sort)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if loading {
                Spacer(); ProgressView("Reading your agents’ logs…"); Spacer()
            } else {
                Table(shown, selection: $selection, sortOrder: $sort, columnCustomization: $columns) {
                    TableColumn("When", value: \.date) { prompt in
                        Text(prompt.date.formatted(.dateTime.month(.abbreviated).day().hour().minute())).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .width(min: 90, ideal: 120, max: 180)
                    .customizationID("when")
                    TableColumn("Agent", value: \.agent) { prompt in
                        HStack(spacing: 6) {
                            VendorLogo(vendor: vendor(prompt.agent), fallback: "sparkles", size: 13)
                            Text(prompt.agentName).lineLimit(1)
                        }
                    }
                    .width(min: 90, ideal: 120, max: 180)
                    .customizationID("agent")
                    TableColumn("Project", value: \.projectName) { prompt in
                        Text(prompt.project ?? "—").lineLimit(1).foregroundStyle(.secondary)
                    }
                    .width(min: 80, ideal: 130, max: 260)
                    .customizationID("project")
                    TableColumn("Prompt", value: \.text) { prompt in
                        Text(prompt.text).lineLimit(2).help(prompt.text)
                    }
                    .customizationID("prompt")
                    TableColumn("Length", value: \.text.count) { prompt in
                        Text("\(prompt.text.count)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .width(min: 50, ideal: 60, max: 90)
                    .customizationID("length")
                    .defaultVisibility(.hidden)
                }
                .contextMenu(forSelectionType: Prompt.ID.self) { ids in
                    Button("Copy") { copy(ids) }
                } primaryAction: { ids in copy(ids) }
                .overlay {
                    if shown.isEmpty {
                        Text(prompts.isEmpty ? "No prompts in the last 30 days." : "Nothing matches.").foregroundStyle(.secondary)
                    }
                }
            }
            footer
        }
        .onCopyCommand { selection.isEmpty ? [] : [NSItemProvider(object: text(of: selection) as NSString)] }
        .task { await load() }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search prompts or projects", text: $search).textFieldStyle(.plain)
            Picker("", selection: $agent) {
                Text("All agents").tag(String?.none)
                Divider()
                ForEach(Self.agents, id: \.self) { id in Text(HookAgent(rawValue: id)?.displayName ?? id).tag(String?.some(id)) }
            }
            .labelsHidden().frame(width: 150)
            Text("\(shown.count)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).help("Read the logs again")
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 8)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Toggle("Save prompts from Cursor, Copilot, and Grok Build", isOn: $savesPrompts)
                .toggleStyle(.switch).controlSize(.small)
                .onChange(of: savesPrompts) { PromptLog.savesPrompts = $0 }
                .help("These agents keep no log Barista can read, so Barista's hooks save each prompt to a file only you can read, in Barista's folder on this Mac. Nothing is sent anywhere.")
            Spacer()
            Text("Claude Code and Codex are read from their own logs. Double-click a row to copy it.").font(.caption).foregroundStyle(.secondary)
            Button("Clear saved") {
                PromptLog.clearSaved()
                Task { await load() }
            }
            .controlSize(.small)
            .help("Delete the prompts Barista saved. Claude Code's and Codex's logs aren't touched.")
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    private func load() async {
        loading = prompts.isEmpty
        prompts = await Task.detached(priority: .userInitiated) { PromptLog.recent(limit: 5000) }.value
        loading = false
    }
    private func vendor(_ agent: String) -> String { HookAgent(rawValue: agent).map(VendorLogo.vendor) ?? agent }
    private func text(of ids: Set<Prompt.ID>) -> String {
        shown.filter { ids.contains($0.id) }.map(\.text).joined(separator: "\n\n")
    }
    private func copy(_ ids: Set<Prompt.ID>) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text(of: ids), forType: .string)
    }
}

extension Prompt {
    /// Sorting key for the Project column.
    var projectName: String { project ?? "" }
}
