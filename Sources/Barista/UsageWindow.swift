import AppKit
import BaristaCore
import SwiftUI

private struct AnalysisRequest: Equatable {
    let query: UsageQuery
    let compare: Bool
    let generated: Date?
}

private struct Analysis: Sendable {
    let data: UsageSelection
    let comparison: UsageSelection?
    let year: [Date: UsageSummary]
    let models: [String]
}

struct AnalyticsView: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var navigation: MainNavigation
    @AppStorage("privacyMode") private var privacy = false
    @State private var analysis: Analysis?
    private var compare: Bool { navigation.compare }
    @State private var measure = ActivityMeasure.tokens
    @State private var named = false

    var body: some View {
        let request = AnalysisRequest(query: navigation.query, compare: compare, generated: runtime.usage?.generatedAt)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                filters
                if let analysis, analysis.data.query == navigation.query {
                    contents(analysis)
                } else if runtime.isRefreshingUsage || runtime.usage != nil {
                    ProgressView("Preparing usage…")
                } else {
                    Text("No usage yet. Connect an agent to get started.").foregroundStyle(.secondary)
                }
            }.padding(20).frame(maxWidth: 1150).frame(maxWidth: .infinity)
        }
        .task(id: request) {
            guard let report = runtime.usage, let index = report.index else { return }
            let value = await Task.detached(priority: .userInitiated) {
                let current = index.select(request.query, now: report.generatedAt)
                let previous = request.compare ? request.query.previous(now: report.generatedAt).map { index.select($0, now: report.generatedAt) } : nil
                var year = request.query
                year.range = .custom
                year.from = Calendar.current.date(byAdding: .weekOfYear, value: -52, to: report.generatedAt) ?? report.generatedAt
                year.through = report.generatedAt
                return Analysis(data: current, comparison: previous, year: index.select(year, now: report.generatedAt).days,
                                models: index.models)
            }.value
            if !Task.isCancelled { analysis = value }
        }
        .onAppear { setDefaultMeasure() }
        .onChange(of: navigation.page) { _ in setDefaultMeasure() }
        .onChange(of: navigation.query.model) { _ in if measure == .time { measure = .tokens } }
        .onChange(of: privacy) { _ in named = false }
        .onChange(of: navigation.query) { _ in named = false }
    }

    private func setDefaultMeasure() {
        if navigation.page == .spend { measure = .cost }
        else if navigation.page == .history && navigation.query.model == nil { measure = .time }
        else { measure = .tokens }
    }

    // Privacy mode numbers projects and models by these lists, so a number means the same thing everywhere.
    private var allTime: PeriodUsage? { runtime.usage?.periods.first { $0.period == .all } }
    private var projectIDs: [String] { (allTime?.projects ?? []).map { $0.project ?? "" } }
    private var modelIDs: [String] { analysis?.models ?? Set(allTime?.agents.flatMap { $0.models.map(\.model) } ?? []).sorted() }

    private var filters: some View {
        let period = runtime.usage?.periods.first { $0.period == .all }
        let models = modelIDs
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Range", selection: $navigation.query.range) {
                    ForEach(UsageRange.allCases, id: \.self) { range in Text(range.title).tag(range) }
                }.labelsHidden().frame(width: 144)
                Toggle("Compare previous", isOn: $navigation.compare).disabled(navigation.query.range == .all)
                Spacer()
                Button("Reset") { navigation.query = UsageQuery(); navigation.compare = false }
                Button { runtime.refreshUsage(force: true) } label: {
                    Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                }
            }
            if navigation.query.range == .custom {
                HStack {
                    DatePicker("From", selection: $navigation.query.from, in: ...Date(), displayedComponents: .date)
                    DatePicker("Through", selection: $navigation.query.through, in: ...Date(), displayedComponents: .date)
                }
            }
            HStack {
                Picker("Agent", selection: $navigation.query.agent) {
                    Text("All agents").tag(nil as UsageAgent?)
                    ForEach(UsageAgent.allCases.filter { $0 != .cursor }, id: \.self) { agent in Text(agent.displayName).tag(Optional(agent)) }
                }
                Picker("Model", selection: $navigation.query.model) {
                    Text("All models").tag(nil as String?)
                    ForEach(models.indices, id: \.self) { i in
                        let model = ModelIdentity(models[i])
                        HStack {
                            if !privacy, let vendor = model.vendor {
                                VendorLogo(vendor: vendor, fallback: "cube", size: 14)
                            }
                            Text(privacy ? "Model \(i + 1)" : model.title)
                        }.tag(Optional(models[i]))
                    }
                }
                Picker("Project", selection: $navigation.query.project) {
                    Text("All projects").tag(nil as String?)
                    ForEach(period?.projects ?? []) { project in
                        Text(privacy ? "Project \(number(project.project ?? "", in: projectIDs))" : project.name).tag(Optional(project.project ?? ""))
                    }
                }
            }.labelsHidden()
        }
    }

    @ViewBuilder private func contents(_ result: Analysis) -> some View {
        let data = result.data
        let totals = data.total
        HStack {
            Picker("Chart metric", selection: $measure) {
                ForEach(ActivityMeasure.allCases, id: \.self) { item in
                    if item != .time || (data.measuresTime && navigation.page != .models && navigation.page != .spend) { Text(item.rawValue).tag(item) }
                }
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 240)
            Spacer()
            if !data.projects.isEmpty {
                UsageExportActions(data: data, names: $named, privacy: privacy)
            }
        }
        if data.projects.isEmpty && totals.seconds == 0 {
            VStack(alignment: .leading, spacing: 8) {
                Label("No activity in this selection", systemImage: "chart.bar").font(.headline)
                Text("Try a wider date range, clear filters or check your agent connections.").foregroundStyle(.secondary)
                Button("Open Agents") { navigation.page = .agents }
            }.padding(.vertical, 12)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 4),
                      alignment: .leading, spacing: 12) {
                if data.measuresTime { WorkspaceNumber(label: "Active time", value: ActivityMeasure.time.label(totals), highlighted: measure == .time) }
                WorkspaceNumber(label: "Tokens", value: ActivityMeasure.tokens.label(totals), highlighted: measure == .tokens)
                WorkspaceNumber(label: "API estimate", value: ActivityMeasure.cost.label(totals), highlighted: measure == .cost)
                WorkspaceNumber(label: "Sessions", value: totals.sessions.formatted())
                WorkspaceNumber(label: "Cache read share", value: totals.cacheShare?.formatted(.percent.precision(.fractionLength(1))) ?? "Unavailable", compact: true)
                WorkspaceNumber(label: "Input", value: totals.input.formatted(), compact: true)
                WorkspaceNumber(label: "Output", value: totals.output.formatted(), compact: true)
                WorkspaceNumber(label: "Cache writes", value: totals.writes.formatted(), compact: true)
            }
            .padding(14)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 14))
            if let previous = result.comparison, compare {
                HStack {
                    Text("Previous period").foregroundStyle(.secondary)
                    Text(measure.label(previous.total)).monospacedDigit()
                    let baseline = measure.value(previous.total)
                    if baseline > 0 {
                        let delta = (measure.value(totals) - baseline) / baseline
                        Text(delta.formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always()))).monospacedDigit()
                    }
                }
            }
            Text(UsageExport.note).font(.caption).foregroundStyle(.secondary)
            if totals.unpriced > 0 { Text("\(totals.unpriced.formatted()) unpriced tokens").foregroundStyle(.orange) }
            if !data.measuresTime { Text("Elapsed time is unavailable by model.").font(.caption) }
            let table = AnalyticsTable(data: data, navigation: navigation, privacy: privacy, measure: measure,
                                       projectIDs: projectIDs, modelIDs: modelIDs)
            if navigation.page == .models || navigation.page == .spend { table }
            ActivityChart(data: data, measure: measure, select: navigation.day)
            if navigation.page != .models && navigation.page != .spend { table }
        }
        if navigation.page == .history {
            Divider()
            Text("Year in review").font(.headline)
            ActivityHeatMap(days: result.year, measure: measure, open: navigation.day)
        }
    }
}

/// A project's or model's number in privacy mode.
func number(_ id: String, in ids: [String]) -> Int { (ids.firstIndex(of: id) ?? ids.count) + 1 }

private struct AnalyticsTable: View {
    struct Row: Identifiable {
        let id: String
        let title: String
        let value: UsageSummary
        var day: Date?
        var agent: UsageAgent?
        var vendor: String?
        var sortName: String { day.map { $0.formatted(.iso8601) } ?? title }
        var seconds: Int { value.seconds }
        var turns: Int { value.turns }
        var tokens: Int { value.tokens }
        var cost: Double { value.cost ?? -1 }
        var sessions: Int { value.sessions }
    }
    let data: UsageSelection
    @ObservedObject var navigation: MainNavigation
    let privacy: Bool
    let measure: ActivityMeasure
    let projectIDs, modelIDs: [String]
    @State private var sort = [KeyPathComparator(\Row.tokens, order: .reverse)]
    @State private var selected: String?

    private var rows: [Row] {
        switch navigation.page {
        case .history:
            return data.days.map { day, value in
                Row(id: String(day.timeIntervalSince1970), title: day.formatted(date: .abbreviated, time: .omitted), value: value, day: day)
            }
        case .projects:
            return data.projects.keys.sorted().map { id in
                Row(id: id, title: privacy ? "Project \(number(id, in: projectIDs))" : UsageSelection.projectLabel(id), value: data.projects[id]!)
            }
        case .usage:
            return data.agents.map { agent, value in Row(id: agent.rawValue, title: agent.displayName, value: value, agent: agent) }
        default:
            return data.models.keys.sorted().map { id in
                let model = ModelIdentity(id)
                return Row(id: id, title: privacy ? "Model \(number(id, in: modelIDs))" : model.title, value: data.models[id]!,
                           vendor: privacy ? nil : model.vendor)
            }
        }
    }

    private var title: String {
        switch navigation.page {
        case .history: "Day"
        case .projects: "Project"
        case .usage: "Agent"
        default: "Model"
        }
    }

    private func rowLabel(_ row: Row) -> some View {
        HStack(spacing: 6) {
            if let vendor = row.vendor ?? row.agent.map(VendorLogo.vendor) {
                VendorLogo(vendor: vendor, fallback: "cube", size: 15).accessibilityHidden(true)
            }
            Text(row.title).lineLimit(1).truncationMode(.tail)
        }.help(row.title)
    }

    var body: some View {
        let showTurns = title == "Model" || !data.measuresTime
        let entries = rows.sorted { $0.sortName < $1.sortName }.sorted(using: sort)
        VStack(alignment: .leading, spacing: 8) {
            if title == "Model", let peak = entries.map({ measure.value($0.value) }).max(), peak > 0 {
                ForEach(entries.sorted { measure.value($0.value) > measure.value($1.value) }.prefix(5)) { row in
                    Button {
                        filter(row)
                    } label: {
                        HStack {
                            rowLabel(row).frame(width: 186, alignment: .leading)
                            UsageMeter(fraction: measure.value(row.value) / peak)
                            Text(measure.label(row.value)).monospacedDigit().frame(width: 84, alignment: .trailing)
                        }
                    }.buttonStyle(.plain)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                Table(entries, selection: $selected, sortOrder: $sort) {
                    TableColumn(title, value: \.sortName) { row in
                        rowLabel(row)
                    }.width(min: 130, ideal: 205)
                    TableColumn(showTurns ? "Requests" : "Active", value: showTurns ? \.turns : \.seconds) { row in
                        Text(showTurns ? row.turns.formatted() : UsageReport.formatDuration(row.seconds)).monospacedDigit()
                    }.width(min: 60, ideal: 75)
                    TableColumn("Tokens", value: \.tokens) { row in Text(row.tokens.formatted()).monospacedDigit() }
                        .width(min: 70, ideal: 95)
                    TableColumn("API est.", value: \.cost) { row in Text(UsageReport.formatCost(row.value.cost)).monospacedDigit() }
                        .width(min: 62, ideal: 82)
                    TableColumn("Sessions", value: \.sessions) { row in Text(row.sessions.formatted()).monospacedDigit() }
                        .width(min: 60, ideal: 76)
                }
                .contextMenu(forSelectionType: String.self) { ids in
                    if let row = entries.first(where: { ids.contains($0.id) }) {
                        Button("Filter by \(title.lowercased())") { filter(row) }
                        Button("Copy tokens") { copy(String(row.tokens)) }
                        Button("Copy API estimate") { if let amount = row.value.cost { copy(String(amount)) } }.disabled(row.cost < 0)
                    }
                } primaryAction: { ids in
                    if let row = entries.first(where: { ids.contains($0.id) }) { filter(row) }
                }
                .frame(minWidth: 260).frame(height: max(selected == nil ? 72 : 285, min(360, CGFloat(entries.count * 27 + 38))))
                if let row = entries.first(where: { $0.id == selected }) {
                    inspector(row).frame(width: 192)
                }
            }
        }
        .workspaceChange(selected)
        .onAppear { updateOrder() }
        .onChange(of: measure) { _ in updateOrder() }
    }

    private func updateOrder() {
        switch measure {
        case .time: sort = [KeyPathComparator(\Row.seconds, order: .reverse)]
        case .cost: sort = [KeyPathComparator(\Row.cost, order: .reverse)]
        case .tokens: sort = [KeyPathComparator(\Row.tokens, order: .reverse)]
        }
    }

    private func filter(_ row: Row) {
        if let day = row.day { navigation.day(day) }
        else if let agent = row.agent { navigation.query.agent = agent; navigation.page = .projects }
        else if navigation.page == .projects { navigation.query.project = row.id; navigation.page = .models }
        else { navigation.query.model = row.id; navigation.page = .projects }
        selected = nil
    }

    private func inspector(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(row.title).font(.headline).lineLimit(2)
                Spacer()
                Button { selected = nil } label: { Label("Close inspector", systemImage: "xmark").labelStyle(.iconOnly) }.buttonStyle(.plain)
            }
            if title == "Model", !privacy {
                Text(row.id).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Divider()
            Text("\(row.tokens.formatted()) tokens")
            Text("\(row.sessions.formatted()) sessions · \(row.value.turns) requests")
            Text("Input \(row.value.input.formatted())")
            Text("Output \(row.value.output.formatted())")
            Text("Cache reads \(row.value.reads.formatted())")
            Text("Cache writes \(row.value.writes.formatted())")
            Button("Filter by \(title.lowercased())") { filter(row) }
            if navigation.page == .projects, !privacy, row.id.hasPrefix("/") {
                Button("Show in Finder") {
                    var folder: ObjCBool = false
                    if FileManager.default.fileExists(atPath: row.id, isDirectory: &folder), folder.boolValue {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: row.id)
                    }
                }
            }
        }.monospacedDigit().padding(10).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
