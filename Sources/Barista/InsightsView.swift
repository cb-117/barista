import AppKit
import BaristaCore
import Charts
import SwiftUI

/// The Limits page: plan limits as wide bars with pace and reset, then cost and tokens for the period,
/// a daily chart, tokens by type, and every model ranked.
struct InsightsView: View {
    /// Limits shows only the plan meters; Spend shows cost and tokens for the period.
    enum Mode { case limits, spend }
    @ObservedObject var runtime: AppRuntime
    var mode: Mode = .limits
    @AppStorage("usagePeriod") private var usagePeriod: String = UsagePeriod.week.rawValue
    @State private var measure: Measure = .cost
    var showTab: (UsageTab) -> Void = { _ in }

    enum Measure: String, CaseIterable { case cost = "Cost", tokens = "Tokens" }

    private var period: PeriodUsage? { runtime.usage?.periods.first { $0.period.rawValue == usagePeriod } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if mode == .limits {
                    limits
                    Text("As each service reports them. Claude Code, Cowork, and Claude chat share your Claude plan; Codex and the ChatGPT app share your ChatGPT plan. The white mark is where even use would be by now.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let period {
                    header(period)
                    ActivityHeatMap(report: runtime.usage, weeks: 52) { showTab(.history) }
                    totals(period)
                    tokensByType(period)
                    breakdown(period)
                    Text("From each agent’s logs on this Mac. Costs are estimates at API list prices, not what a subscription charges.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(runtime.isRefreshingUsage ? "Reading agent logs…" : "No usage yet").foregroundStyle(.secondary)
                }
            }
            .padding(28)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .tint(CoffeeTheme.accent)
    }

    // MARK: Limits

    private var limits: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Limits").font(.title2.weight(.semibold))
                Spacer()
                if runtime.isRefreshingUsage { ProgressView().controlSize(.small) }
                else { Button("Refresh") { runtime.refreshUsage(force: true) }.buttonStyle(.link) }
            }
            ForEach(runtime.usage?.limits ?? [], id: \.agent) { plan in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        VendorLogo(vendor: VendorLogo.vendor(plan.agent), fallback: AgentStyle.symbol(plan.agent), size: 16)
                        Text(planTitle(plan)).font(.headline)
                        if let name = plan.plan { Text(name).font(.caption).foregroundStyle(.secondary) }
                    }
                    if plan.available, !plan.windows.isEmpty {
                        ForEach(plan.windows, id: \.id) { window in LimitCard(window: window, color: AgentStyle.color(plan.agent)) }
                    } else {
                        UnavailableCard(text: unavailableText(plan.agent))
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    VendorLogo(vendor: "grok", fallback: "cube", size: 16)
                    Text("Grok Build").font(.headline)
                }
                UnavailableCard(text: "Grok Build doesn’t share plan limits with other apps yet. Its sessions keep your Mac awake and count in Spend once it writes usage to disk.")
            }
        }
    }

    private func planTitle(_ plan: PlanLimits) -> String {
        switch plan.agent {
        case .claude: "Claude · Claude Code, Cowork, and chat"
        case .codex: "ChatGPT · Codex and the ChatGPT app"
        case .cursor: "Cursor"
        }
    }
    private func unavailableText(_ agent: UsageAgent) -> String {
        switch agent {
        case .claude: "No data yet. Turn on Claude under Agents → Accounts, or run Claude Code once."
        case .codex: "No data yet. Turn on ChatGPT under Agents → Accounts, or run Codex once."
        case .cursor: "Cursor doesn’t share plan limits with other apps."
        }
    }

    // MARK: Header and chart

    private func header(_ period: PeriodUsage) -> some View {
        HStack(alignment: .top, spacing: 32) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(measure == .cost ? money(period.estimatedCost) : compact(period.totalTokens))
                        .font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("\(period.agents.reduce(0) { $0 + $1.totals.sessions }) sessions · \(period.period.label)\(measure == .cost ? " · API estimate" : "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(period.agents.filter { $0.totals.sessions > 0 || $0.totals.totalTokens > 0 }
                    .sorted { share($0, period) > share($1, period) }, id: \.agent) { agent in
                    HStack(alignment: .firstTextBaseline) {
                        VendorLogo(vendor: VendorLogo.vendor(agent.agent), fallback: AgentStyle.symbol(agent.agent), size: 14)
                            .foregroundStyle(AgentStyle.color(agent.agent))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text(agent.agent.displayName).font(.callout.weight(.medium))
                                Text("\(agent.totals.sessions) sessions").font(.caption).foregroundStyle(.secondary)
                            }
                            Text("\(percent(share(agent, period))) of \(measure == .cost ? "cost" : "tokens")").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 16)
                        Text(measure == .cost ? money(agent.totals.estimatedCost ?? 0) : compact(agent.totals.totalTokens))
                            .font(.callout.weight(.semibold)).monospacedDigit()
                    }
                }
            }
            .frame(width: 290)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(measure == .cost ? "Daily cost" : "Daily tokens").font(.headline)
                    Spacer()
                    Picker("", selection: $measure) { ForEach(Measure.allCases, id: \.self) { Text($0.rawValue) } }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 150)
                    Picker("", selection: $usagePeriod) {
                        ForEach(UsagePeriod.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                    }
                    .labelsHidden().frame(width: 120)
                }
                Chart(days(period), id: \.date) { day in
                    AreaMark(x: .value("Day", day.date), y: .value(measure.rawValue, measure == .cost ? day.cost : Double(day.tokens)))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(LinearGradient(colors: [CoffeeTheme.accent.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Day", day.date), y: .value(measure.rawValue, measure == .cost ? day.cost : Double(day.tokens)))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(CoffeeTheme.accent)
                }
                .chartYAxis {
                    AxisMarks { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let number = value.as(Double.self) { Text(measure == .cost ? money(number) : compact(Int(number))) }
                        }
                    }
                }
                .frame(height: 190)
            }
        }
    }

    // MARK: Totals

    private func totals(_ period: PeriodUsage) -> some View {
        let all = sum(period)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Totals").font(.headline)
            HStack(spacing: 0) {
                stat("Processed tokens", compact(all.totalTokens))
                stat("Cached input", compact(all.cacheReadTokens))
                stat("Uncached input", compact(all.inputTokens))
                stat("Output", compact(all.outputTokens))
                stat("Active time", Duration.seconds(period.activeSeconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))
            }
        }
    }
    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tokensByType(_ period: PeriodUsage) -> some View {
        let all = sum(period)
        let parts: [(String, Int, Double)] = [("Input", all.inputTokens, 0.45), ("Cache read", all.cacheReadTokens, 0.25),
                                              ("Cache write", all.cacheWriteTokens, 0.7), ("Output", all.outputTokens, 1)]
        let total = max(1, parts.reduce(0) { $0 + $1.1 })
        return VStack(alignment: .leading, spacing: 8) {
            Text("Tokens by type").font(.headline)
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(parts, id: \.0) { part in
                        Capsule().fill(Color.primary.opacity(part.2))
                            .frame(width: max(part.1 > 0 ? 3 : 0, geometry.size.width * CGFloat(part.1) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 8)
            HStack(spacing: 16) {
                ForEach(parts, id: \.0) { part in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(part.2)).frame(width: 9, height: 9)
                        Text(part.0).foregroundStyle(.secondary)
                        Text(compact(part.1)).monospacedDigit()
                    }
                    .font(.caption)
                }
            }
        }
    }

    // MARK: Breakdown

    private func breakdown(_ period: PeriodUsage) -> some View {
        let models = period.agents.flatMap { agent in agent.models.map { (agent: agent.agent, totals: $0) } }
        let total = max(0.0001, models.reduce(0) { $0 + measureValue($1.totals) })
        let rows = models.map { ModelRow(agent: $0.agent, totals: $0.totals, share: measureValue($0.totals) / total) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Models").font(.headline)
                Spacer()
                Button("Projects") { showTab(.projects) }.buttonStyle(.link)
                Button("History") { showTab(.history) }.buttonStyle(.link)
            }
            if #available(macOS 14.0, *) {
                ModelTable(rows: rows).frame(height: CGFloat(min(rows.count, 14)) * 28 + 34)
            }
        }
    }

    // MARK: Data

    private func measureValue(_ totals: UsageTotals) -> Double {
        measure == .cost ? totals.estimatedCost ?? 0 : Double(totals.totalTokens)
    }
    private func share(_ agent: AgentUsage, _ period: PeriodUsage) -> Double {
        let total = period.agents.reduce(0) { $0 + measureValue($1.totals) }
        return total > 0 ? measureValue(agent.totals) / total : 0
    }
    private struct TokenSum {
        var inputTokens = 0, outputTokens = 0, cacheReadTokens = 0, cacheWriteTokens = 0
        var totalTokens: Int { inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens }
    }
    private func sum(_ period: PeriodUsage) -> TokenSum {
        period.agents.reduce(into: TokenSum()) { all, agent in
            all.inputTokens += agent.totals.inputTokens
            all.outputTokens += agent.totals.outputTokens
            all.cacheReadTokens += agent.totals.cacheReadTokens
            all.cacheWriteTokens += agent.totals.cacheWriteTokens
        }
    }
    /// Every project's days added together, oldest first.
    private func days(_ period: PeriodUsage) -> [(date: Date, cost: Double, tokens: Int)] {
        var byDay: [String: (Double, Int)] = [:]
        for project in period.projects {
            for day in project.days {
                let current = byDay[day.date] ?? (0, 0)
                byDay[day.date] = (current.0 + day.estimatedCost, current.1 + day.totalTokens)
            }
        }
        let parser = DateFormatter()
        parser.dateFormat = "yyyy-MM-dd"
        return byDay.compactMap { key, value in parser.date(from: key).map { ($0, value.0, value.1) } }.sorted { $0.date < $1.date }
    }
    private func money(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(value >= 1000 ? 0 : 2)))
    }
    private func compact(_ value: Int) -> String { value.formatted(.number.notation(.compactName).precision(.significantDigits(3))) }
    private func percent(_ value: Double) -> String {
        value < 0.001 && value > 0 ? "<0.1%" : value.formatted(.percent.precision(.fractionLength(1)))
    }
}

/// One limit window: big percentage on the left, a wide bar with the pace mark and a reset chip.
private struct LimitCard: View {
    let window: LimitWindow
    let color: Color

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(window.label).font(.callout).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(Int(window.usedPercent.rounded()))%").font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("used").font(.caption).foregroundStyle(.secondary)
                }
                if let projected = window.projectedPercent {
                    Text("On pace for \(Int(projected))%")
                        .font(.caption).foregroundStyle(window.pace == "over" ? .orange : .secondary)
                }
            }
            .frame(width: 140, alignment: .leading)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08))
                    RoundedRectangle(cornerRadius: 6)
                        .fill(fill.opacity(0.75))
                        .frame(width: geometry.size.width * min(1, window.usedPercent / 100))
                    if let elapsed = window.elapsedPercent {
                        Rectangle().fill(Color.primary).frame(width: 2, height: geometry.size.height + 6)
                            .offset(x: geometry.size.width * min(1, elapsed / 100) - 1)
                            .help("Where even use would be by now")
                    }
                    if let reset = window.resetsAt {
                        HStack {
                            Spacer()
                            Label(Self.left(reset), systemImage: "arrow.clockwise")
                                .font(.caption.weight(.medium)).monospacedDigit()
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 4))
                                .foregroundStyle(.white)
                                .padding(.trailing, 6)
                        }
                    }
                }
            }
            .frame(height: 28)
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    private var fill: Color { window.usedPercent >= 95 ? .red : window.pace == "over" ? .orange : color }
    static func left(_ date: Date) -> String {
        let seconds = max(0, date.timeIntervalSinceNow)
        return Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
    }
}

private struct UnavailableCard: View {
    let text: String
    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Each agent's mark and color, used across usage views.
enum AgentStyle {
    static func color(_ agent: UsageAgent) -> Color {
        switch agent {
        case .claude: Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex: Color(white: 0.92)
        case .cursor: .indigo
        }
    }
    static func symbol(_ agent: UsageAgent) -> String {
        switch agent {
        case .claude: "asterisk"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .cursor: "cursorarrow.rays"
        }
    }
}

struct ModelRow: Identifiable {
    var id: String { "\(agent.rawValue)-\(totals.model)" }
    let agent: UsageAgent
    let totals: UsageTotals
    let share: Double
    var model: String { totals.model }
    var cost: Double { totals.estimatedCost ?? 0 }
    var tokens: Int { totals.totalTokens }
    var input: Int { totals.inputTokens }
    var output: Int { totals.outputTokens }
    var cacheRead: Int { totals.cacheReadTokens }
    var sessions: Int { totals.sessions }
    var agentName: String { agent.displayName }
}

/// Every model in the period: click a header to sort, drag edges to resize, right-click a header to pick columns.
@available(macOS 14.0, *)
struct ModelTable: View {
    let rows: [ModelRow]
    @State private var sort = [KeyPathComparator(\ModelRow.cost, order: .reverse)]
    @SceneStorage("modelColumns") private var columns: TableColumnCustomization<ModelRow>

    var body: some View {
        Table(rows.sorted(using: sort), sortOrder: $sort, columnCustomization: $columns) {
            TableColumn("Model", value: \.model) { row in
                HStack(spacing: 6) {
                    VendorLogo(vendor: VendorLogo.vendor(row.agent), fallback: AgentStyle.symbol(row.agent), size: 12)
                    Text(row.model).lineLimit(1)
                }
            }
            .width(min: 140, ideal: 220).customizationID("model")
            TableColumn("Agent", value: \.agentName) { Text($0.agentName).foregroundStyle(.secondary) }
                .width(min: 70, ideal: 100).customizationID("agent")
            TableColumn("Cost", value: \.cost) { Text(money($0.cost)).monospacedDigit() }
                .width(min: 70, ideal: 90).customizationID("cost")
            TableColumn("Share", value: \.share) { row in
                HStack(spacing: 6) {
                    Capsule().fill(AgentStyle.color(row.agent)).frame(width: max(3, 50 * row.share), height: 4)
                    Text(row.share.formatted(.percent.precision(.fractionLength(1)))).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .width(min: 90, ideal: 110).customizationID("share")
            TableColumn("Tokens", value: \.tokens) { Text(compact($0.tokens)).monospacedDigit() }
                .width(min: 60, ideal: 80).customizationID("tokens")
            TableColumn("Input", value: \.input) { Text(compact($0.input)).monospacedDigit().foregroundStyle(.secondary) }
                .width(min: 60, ideal: 70).customizationID("input").defaultVisibility(.hidden)
            TableColumn("Output", value: \.output) { Text(compact($0.output)).monospacedDigit().foregroundStyle(.secondary) }
                .width(min: 60, ideal: 70).customizationID("output").defaultVisibility(.hidden)
            TableColumn("Cache read", value: \.cacheRead) { Text(compact($0.cacheRead)).monospacedDigit().foregroundStyle(.secondary) }
                .width(min: 70, ideal: 80).customizationID("cacheRead").defaultVisibility(.hidden)
            TableColumn("Sessions", value: \.sessions) { Text("\($0.sessions)").monospacedDigit().foregroundStyle(.secondary) }
                .width(min: 60, ideal: 70).customizationID("sessions").defaultVisibility(.hidden)
        }
        .contextMenu(forSelectionType: ModelRow.ID.self) { ids in
            Button("Copy model name") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(rows.filter { ids.contains($0.id) }.map(\.model).joined(separator: "\n"), forType: .string)
            }
        }
    }
    private func money(_ value: Double) -> String { value.formatted(.currency(code: "USD").precision(.fractionLength(value >= 1000 ? 0 : 2))) }
    private func compact(_ value: Int) -> String { value.formatted(.number.notation(.compactName).precision(.significantDigits(3))) }
}
