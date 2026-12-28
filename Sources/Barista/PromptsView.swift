import AppKit
import BaristaCore
import SwiftUI

/// Search is applied while reading. Only requested pages enter table state.
@available(macOS 14.0, *)
struct PromptsView: View {
    @AppStorage("privacyMode") private var privacy = false
    @State private var clearFailed = false
    @State private var confirmClear = false
    @State private var prompts: [Prompt] = []
    @State private var loading = true
    @State private var search = ""
    @State private var agent: String?
    @State private var sort = [KeyPathComparator(\Prompt.date, order: .reverse)]
    @State private var selection = Set<Prompt.ID>()
    @State private var feed: PromptFeed?
    @State private var revision = 0
    @State private var request = UUID()
    @State private var tail = Set<Prompt.ID>()
    @State private var moreTask: Task<Void, Never>?
    @State private var settingsFailed = false
    @State private var disabled = Set(HookAgent.supported.filter { !PromptLog.enabled($0) })
    private struct Filter: Hashable {
        let agent: String?
        let search: String
        let revision: Int
    }
    @SceneStorage("promptColumns") private var columns: TableColumnCustomization<Prompt>

    private static let agents = HookAgent.supported.map(\.rawValue)

    private var shown: [Prompt] { prompts.sorted(using: sort) }

    var body: some View {
        if privacy {
            ContentUnavailableView("Prompts are hidden", systemImage: "eye.slash", description: Text("Turn off Privacy Mode to view or copy prompts."))
        } else {
            content
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            toolbar
            if loading && prompts.isEmpty {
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
                            Text(prompt.agentName).lineLimit(1).onAppear { reached(prompt) }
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
                        Text(prompt.text).lineLimit(2)
                            .onAppear { reached(prompt) }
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
                }
                .overlay {
                    if shown.isEmpty {
                        Text(prompts.isEmpty ? "No prompts in the last 30 days." : "Nothing matches.").foregroundStyle(.secondary)
                    }
                }
            }
            if selection.count == 1, let selected = shown.first(where: { selection.contains($0.id) }) {
                Divider()
                HStack(alignment: .top) {
                    ScrollView {
                        Text(selected.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 130)
                    Button("Copy") { copy(selection) }
                }.padding()
            }
            footer
        }
        .onCopyCommand { selection.isEmpty ? [] : [NSItemProvider(object: text(of: selection) as NSString)] }
        .task(id: Filter(agent: agent, search: search, revision: revision)) {
            reset()
            if !search.isEmpty { try? await Task.sleep(for: .milliseconds(220)) }
            guard !Task.isCancelled else { return }
            await page(reset: true)
        }
        .onChange(of: sort) { _ in tail = Set(shown.suffix(8).map(\.id)) }
        .onDisappear { reset() }
        .alert("Could not save prompt preferences", isPresented: $settingsFailed) {
            Button("OK", role: .cancel) {}
        }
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
            Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).help("Read the logs again")
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 8)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Menu("Save prompts") {
                ForEach(HookAgent.supported, id: \.self) { source in
                    Toggle(source.displayName, isOn: Binding(get: { !disabled.contains(source) }, set: { value in
                        do {
                            try PromptLog.configure(source, enabled: value)
                            if value { disabled.remove(source) } else { disabled.insert(source) }
                            revision += 1
                        } catch { settingsFailed = true }
                    }))
                }
            }.fixedSize()
            .help("Off by default. Turn on an agent to keep a copy of each new prompt on this Mac. Claude Code and Codex prompts also appear here from their own logs. Saved copies remain until cleared.")
            Spacer()
            if loading && !prompts.isEmpty { ProgressView().controlSize(.small) }
            else if feed?.hasMore == true {
                Button("Load 100 more") { loadMore() }
                    .buttonStyle(.link)
            }
            Button("Clear saved…") { confirmClear = true }
                .confirmationDialog("Delete all prompts saved by Barista?", isPresented: $confirmClear, titleVisibility: .visible) {
                    Button("Delete saved prompts", role: .destructive) {
                        guard PromptLog.clearSaved() else { clearFailed = true; return }
                        selection.removeAll()
                        revision += 1
                    }
                } message: { Text("This cannot be undone. Claude Code and Codex logs will remain on disk.") }
            .controlSize(.small)
            .alert("Could not delete saved prompts", isPresented: $clearFailed) {
                Button("OK", role: .cancel) {}
            } message: { Text("Check access to Barista’s data folder and try again.") }
            .help("Delete the prompts Barista saved. Claude Code's and Codex's logs aren't touched.")
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    private func reset() {
        moreTask?.cancel()
        request = UUID()
        feed = nil
        prompts = []
        tail.removeAll()
        selection.removeAll()
        loading = true
    }

    private func reached(_ row: Prompt) {
        if tail.contains(row.id) { loadMore() }
    }

    private func loadMore() {
        guard !loading, feed?.hasMore == true else { return }
        loading = true
        moreTask = Task { await page(reset: false) }
    }

    private func page(reset: Bool) async {
        let id = request, previous = reset ? nil : feed
        let query = search, source = agent
        let worker = Task.detached(priority: .userInitiated) {
            var cursor = previous ?? PromptFeed(agent: source, search: query)
            let rows = cursor.next()
            return (cursor, rows)
        }
        let (cursor, rows) = await withTaskCancellationHandler {
            await worker.value
        } onCancel: { worker.cancel() }
        guard !Task.isCancelled, request == id, !privacy else { return }
        feed = cursor
        prompts.append(contentsOf: rows)
        tail = Set(shown.suffix(8).map(\.id))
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
