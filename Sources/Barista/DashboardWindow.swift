import BaristaCore
import SwiftUI

private enum DashboardSection: String, CaseIterable, Identifiable {
    case metrics = "Today", tasks = "Live work", plans = "Plan limits", activity = "Activity"
    case health = "System health", projects = "Recent projects", advisor = "Workload Advisor"
    var id: String { rawValue }
    var page: MainPage {
        switch self {
        case .metrics: .usage
        case .tasks: .sessions
        case .plans: .limits
        case .activity: .history
        case .health, .advisor: .mac
        case .projects: .projects
        }
    }
}

struct DashboardView: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var session: AwakeSession
    @ObservedObject var navigation: MainNavigation
    @AppStorage("privacyMode") private var privacy = false
    @AppStorage("dashboardOrder") private var order = ""
    @AppStorage("dashboardHidden") private var hidden = ""
    @AppStorage("dashboardSmall") private var small = ""
    @State private var customizing = false
    @State private var today: UsageSelection?
    @State private var measure = ActivityMeasure.tokens
    @State private var requested = 2
    @State private var minutes = 60

    private var sections: [DashboardSection] {
        let saved = order.split(separator: "|").compactMap { DashboardSection(rawValue: String($0)) }
        return saved + DashboardSection.allCases.filter { !saved.contains($0) }
    }
    private var tasks: [CoffeeLease] { session.sessions.filter { $0.source != .manual } }
    private var limits: [PlanLimits] { runtime.usage?.limits.filter { $0.available && !$0.windows.isEmpty } ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                controls
                ForEach(sections) { item in
                    if !hidden.contains(item.id) {
                        let compact = small.contains(item.id)
                        VStack(alignment: .leading, spacing: compact ? 7 : 11) {
                            Button {
                                if [.metrics, .activity, .projects].contains(item) { navigation.drillIn(.today) }
                                navigation.page = item.page
                            } label: {
                                HStack {
                                    Image(systemName: item.page.symbol).foregroundStyle(CoffeeTheme.accent).frame(width: 17)
                                    Text(item.rawValue).font(.headline)
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            section(item, compact: compact)
                        }
                        .padding(.horizontal, compact ? 12 : 17).padding(.vertical, compact ? 10 : 14)
                        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
            .workspaceChange(order).workspaceChange(hidden).workspaceChange(small)
            .workspaceChange(session.sessions.map(\.id))
            .padding(.horizontal, 22).padding(.vertical, 16).frame(maxWidth: 990).frame(maxWidth: .infinity)
        }
        .onAppear { session.refresh(); runtime.refreshUsage(); runtime.watchMetrics(true) }
        .onDisappear { runtime.watchMetrics(false) }
        .task(id: runtime.usage?.generatedAt) {
            guard let report = runtime.usage else { return }
            let result = await Task.detached(priority: .userInitiated) {
                report.index?.select(UsageQuery(range: .today), now: report.generatedAt)
            }.value
            if !Task.isCancelled { today = result }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle().fill(session.isActive ? Color.green : Color.secondary).frame(width: 9, height: 9)
                Text(session.isActive ? "Awake" : "Resting").font(.system(size: 22, weight: .semibold, design: .rounded))
                let count = tasks.filter { $0.source == .agent }.count
                Text("\(count) active \(count == 1 ? "agent" : "agents")")
                    .foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
                Spacer()
                Button { customizing = true } label: {
                    Label("Customize", systemImage: "slider.horizontal.3")
                }.popover(isPresented: $customizing) { customization }
            }
            if session.batteryBlocked {
                Text("Battery protection is active. Connect power to start a timer.").foregroundStyle(.secondary)
            } else if let manual = session.manualSession {
                HStack {
                    Text(manual.expiresAt == nil ? "Until stopped" : session.menuBarCountdown).font(.title3.bold()).monospacedDigit()
                    Spacer()
                    if manual.expiresAt != nil { Button("+1 hour") { session.addTime(3600) }.disabled(!session.canAddTime(3600)) }
                    Button("Stop my timer") { session.stopManual() }.buttonStyle(.borderedProminent)
                }
            } else {
                HStack {
                    Text("Keep awake").font(.headline)
                    ForEach([15, 60, 240], id: \.self) { value in
                        Button(value < 60 ? "\(value)m" : "\(value / 60)h") { runtime.startManual(seconds: Double(value * 60)) }
                    }
                    Button("Until stopped") { runtime.startManual(seconds: nil) }
                }
            }
        }
        .padding(.vertical, 4)
        .workspaceChange(session.isActive)
    }

    @ViewBuilder private func section(_ item: DashboardSection, compact: Bool) -> some View {
        switch item {
        case .metrics:
            if let total = today?.total {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), alignment: .leading)], alignment: .leading, spacing: 10) {
                    statistic("Active", ActivityMeasure.time.label(total), compact)
                    statistic("Tokens", ActivityMeasure.tokens.label(total), compact)
                    statistic("API estimate", ActivityMeasure.cost.label(total), compact)
                    statistic("Agent capacity", runtime.metrics == nil ? "Sampling" : "\(Advisor.capacity(runtime.metrics).agents) est.", compact)
                }
            } else { Text("Waiting for usage…").foregroundStyle(.secondary) }
        case .tasks:
            if tasks.isEmpty { Text("No active tasks").foregroundStyle(.secondary) }
            ForEach(tasks.prefix(compact ? 2 : 6)) { task in
                Button {
                    navigation.sessionID = task.id
                    navigation.page = .sessions
                } label: {
                    HStack {
                        VendorLogo(vendor: privacy ? "" : VendorLogo.forSession(task.title) ?? "",
                                   fallback: task.source == .agent ? "terminal" : "clock", size: 16)
                            .foregroundStyle(.secondary).frame(width: 20).accessibilityHidden(true)
                        Text(privacy ? task.source.rawValue.capitalized : task.title).lineLimit(1)
                        Spacer()
                        if let progress = task.progress { UsageMeter(fraction: progress).frame(width: 102) }
                        Text(AwakeSession.formatTime(max(0, session.currentDate.timeIntervalSince(task.startedAt))))
                            .font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 65, alignment: .trailing)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        case .plans:
            if limits.isEmpty { Button("Connect an account in Agents") { navigation.page = .agents }.buttonStyle(.link) }
            ForEach(limits, id: \.agent) { plan in
                ForEach(plan.windows.prefix(compact ? 1 : 3), id: \.id) { window in
                    HStack {
                        VendorLogo(vendor: VendorLogo.vendor(plan.agent), fallback: AgentStyle.symbol(plan.agent), size: 15)
                        Text("\(plan.name) · \(window.label)").frame(width: 164, alignment: .leading)
                        UsageMeter(fraction: window.usedPercent / 100,
                                   color: window.pace == "over" ? Color.orange : AgentStyle.color(plan.agent))
                        Text("\(max(0, Int(100 - window.usedPercent)))% left").monospacedDigit().frame(width: 76, alignment: .trailing)
                    }
                }
            }
        case .activity:
            if let today {
                Picker("Metric", selection: $measure) {
                    ForEach(ActivityMeasure.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 230)
                ActivityChart(data: today, measure: measure, height: compact ? 82 : 156) { date in
                    navigation.drillIn(.today)
                    navigation.day(date)
                }
            }
        case .health:
            if let m = runtime.metrics {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), alignment: .leading)], spacing: 10) {
                    statistic("CPU", m.cpuPercent.map { "\(Int($0))%" } ?? "Sampling", compact)
                    statistic("Memory", "\(Int(m.memoryPercent))%", compact)
                    statistic("Thermal", m.thermal.capitalized, compact)
                    if let battery = m.battery { statistic("Battery", "\(battery.percent)%", compact) }
                }
            } else { Text("Sampling…") }
        case .projects:
            let recent = runtime.usage?.periods.first { $0.period == .today }?.projects ?? []
            if recent.isEmpty { Text("No project activity today").foregroundStyle(.secondary) }
            let ids = (runtime.usage?.periods.first { $0.period == .all }?.projects ?? []).map { $0.project ?? "" }
            ForEach(recent.prefix(compact ? 2 : 5)) { project in
                Button {
                    navigation.drillIn(.today)
                    navigation.query.project = project.project ?? ""
                    navigation.page = .projects
                } label: {
                    HStack {
                        Text(privacy ? "Project \(number(project.project ?? "", in: ids))" : project.name).lineLimit(1)
                        Spacer()
                        Text(UsageReport.formatDuration(project.totals.activeSeconds))
                        Text(UsageReport.formatCost(project.totals.estimatedCost)).frame(width: 84, alignment: .trailing)
                    }.monospacedDigit().contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        case .advisor: advisor(compact)
        }
    }

    private func statistic(_ label: String, _ value: String, _ compact: Bool) -> some View {
        WorkspaceNumber(label: label, value: value, compact: compact, highlighted: label == "Active")
    }

    private func advisor(_ compact: Bool) -> some View {
        let plans = limits.flatMap { plan in
            plan.windows.filter(\.isPlanWindow).map { Advisor.Plan(agent: plan.name, label: $0.label, usedPercent: $0.usedPercent, resetsAt: $0.resetsAt, limitAt: $0.limitAt) }
        }
        let advice = Advisor.preflight(requestedAgents: requested, minutes: Double(minutes), metrics: runtime.metrics, plans: plans,
            metricsAge: runtime.metricsHistory.last.map { Date().timeIntervalSince($0.date) } ?? 0,
            plansAge: limits.compactMap(\.observedAt).min().map { Date().timeIntervalSince($0) })
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Stepper("\(requested) agents", value: $requested, in: 1...12)
                Stepper("\(minutes) minutes", value: $minutes, in: 15...480, step: 15)
            }.fixedSize()
            Text("\(advice.recommendedAgents) recommended · \(advice.confidence) confidence").font(.headline)
            Text((advice.reasons + advice.unknowns.map { "Missing or stale · \($0)" } + advice.recommendations)
                .prefix(compact ? 1 : 6).joined(separator: "\n")).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func membership(_ list: Binding<String>, item: DashboardSection, invert: Bool = false) -> Binding<Bool> {
        Binding(get: { list.wrappedValue.contains(item.id) != invert }, set: { enabled in
            var values = Set(list.wrappedValue.split(separator: "|").map(String.init))
            if enabled != invert { values.insert(item.id) } else { values.remove(item.id) }
            list.wrappedValue = values.sorted().joined(separator: "|")
        })
    }

    private var customization: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dashboard sections").font(.headline)
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, item in
                HStack {
                    Toggle(item.rawValue, isOn: membership($hidden, item: item, invert: true))
                    Spacer()
                    Toggle("Compact", isOn: membership($small, item: item))
                    Button { move(index, -1) } label: { Image(systemName: "chevron.up") }.disabled(index == 0).accessibilityLabel("Move up")
                    Button { move(index, 1) } label: { Image(systemName: "chevron.down") }.disabled(index == sections.count - 1).accessibilityLabel("Move down")
                }
            }
            HStack {
                Button("Reset") { hidden = ""; small = ""; order = "" }
                Spacer()
                Button("Done") { customizing = false }.keyboardShortcut(.defaultAction)
            }
        }.padding().frame(width: 390)
    }

    private func move(_ index: Int, _ delta: Int) {
        var values = sections
        guard values.indices.contains(index + delta) else { return }
        values.swapAt(index, index + delta)
        order = values.map(\.id).joined(separator: "|")
    }
}
