import AppKit
import BaristaCore
import Combine
import SwiftUI

/// Legacy raw values preserve saved pages and deep links.
enum MainPage: String, CaseIterable, Identifiable {
    case dashboard, history, agents, usage, limits, spend, models, projects, sessions, prompts
    case mac, battery, schedule, notifications, general, updates, about
    static let overview: [MainPage] = [.dashboard, .history, .agents]
    static let intelligence: [MainPage] = [.usage, .limits, .spend, .models]
    static let workspace: [MainPage] = [.projects, .sessions, .prompts]
    static let system: [MainPage] = [.mac, .battery, .schedule]
    static let settings: [MainPage] = [.general, .updates, .about]
    static let destinations = overview + intelligence + workspace + system
    var analytics: Bool { [.usage, .spend, .models, .projects, .history].contains(self) }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .history: "Activity"
        case .mac: "Performance"
        case .schedule: "Automations"
        default: rawValue.capitalized
        }
    }
    var symbol: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .history: "waveform.path.ecg"
        case .agents: "link"
        case .usage: "chart.bar"
        case .limits: "gauge.with.dots.needle.67percent"
        case .spend: "dollarsign.circle"
        case .models: "cube"
        case .projects: "folder"
        case .sessions: "clock"
        case .prompts: "text.bubble"
        case .mac: "laptopcomputer"
        case .battery: "battery.75percent"
        case .schedule: "calendar"
        case .notifications: "bell"
        case .general: "gearshape"
        case .updates: "arrow.down.circle"
        case .about: "info.circle"
        }
    }
}

@MainActor
final class MainNavigation: ObservableObject {
    @Published var page = MainPage(rawValue: UserDefaults.standard.string(forKey: "mainPage") ?? "") ?? .dashboard {
        didSet { UserDefaults.standard.set(page.rawValue, forKey: "mainPage") }
    }
    @Published var compact = UserDefaults.standard.bool(forKey: "sidebarCompact") {
        didSet { UserDefaults.standard.set(compact, forKey: "sidebarCompact"); onCompactChange?(compact) }
    }
    @Published var configuration = MainPage.general
    let moveSelection = PassthroughSubject<Int, Never>()
    @Published var palette = false
    @Published var compare = false
    @Published var query = UsageQuery(range: UsageRange(rawValue: UserDefaults.standard.string(forKey: "usagePeriod") ?? "") ?? .week) {
        didSet {
            if !drillingIn, query.range != oldValue.range, query.range != .custom {
                UserDefaults.standard.set(query.range.rawValue, forKey: "usagePeriod")
            }
        }
    }
    private var drillingIn = false
    /// Show a period for one look, keeping the period you chose for next time.
    func drillIn(_ range: UsageRange) {
        drillingIn = true
        query = UsageQuery(range: range)
        drillingIn = false
    }
    @Published var sessionID: String?
    var onCompactChange: ((Bool) -> Void)?

    func show(_ destination: MainPage) {
        palette = false
        if MainPage.settings.contains(destination) {
            configuration = destination
            page = .general
        } else {
            page = destination
        }
    }

    /// The seven days from a local date (yyyy-MM-dd), the same ones wherever you've travelled since.
    func week(from monday: String) {
        let parts = monday.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let start = Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return }
        var week = UsageQuery(range: .custom)
        week.from = start
        week.through = Calendar.current.date(byAdding: .day, value: 6, to: start) ?? start
        query = week
    }

    func day(_ date: Date) {
        query.from = date
        query.through = date
        query.range = .custom
        page = .history
    }
}

struct MainSidebar: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var navigation: MainNavigation
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                if !navigation.compact {
                    Image(systemName: "cup.and.saucer.fill").foregroundStyle(CoffeeTheme.accent)
                    Text("Barista").font(.title3.bold())
                    Spacer()
                }
                Button { navigation.compact.toggle() } label: {
                    Label("Toggle sidebar", systemImage: "sidebar.left").labelStyle(.iconOnly)
                }.help("Toggle sidebar (⌘0)").focusable(false)
            }.padding(.horizontal, 12).padding(.vertical, 6)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        group("Overview", MainPage.overview)
                        group("Intelligence", MainPage.intelligence)
                        group("Workspace", MainPage.workspace)
                        group("System", MainPage.system)
                    }
                }
                .onAppear { proxy.scrollTo(navigation.page) }
                .onChange(of: navigation.page) { page in proxy.scrollTo(page) }
            }
            Divider()
            VStack(spacing: 0) {
                action(.notifications, "Notifications", "bell")
                action(.general, "Settings", "gearshape")
                action(.about, "Help", "questionmark.circle")
            }.padding(.bottom, 6)
        }
        .padding(.horizontal, 7).buttonStyle(.plain)
    }

    private func action(_ page: MainPage, _ title: String, _ symbol: String) -> some View {
        // Settings and Help are two views of one page.
        let shown = navigation.page == .general && navigation.configuration == .about ? .about : navigation.page
        let selected = shown == page
        return Button { navigation.show(page) } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol).frame(width: 18)
                    .foregroundStyle(selected ? CoffeeTheme.accent : Color.secondary)
                if !navigation.compact {
                    Text(title).fontWeight(selected ? .semibold : .regular)
                    Spacer()
                }
                if page == .agents && runtime.agentsNeedingAttention > 0 {
                    Circle().fill(.orange).frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 27)
            .background(CoffeeTheme.accent.opacity(selected ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(page == .agents && runtime.agentsNeedingAttention > 0 ? "Agents, setup needed" : title)
        .accessibilityAddTraits(selected ? .isSelected : []).help(title).id(page)
    }

    private func group(_ title: String, _ pages: [MainPage]) -> some View {
        Group {
            if !navigation.compact {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.leading, 10).padding(.top, 9).padding(.bottom, 3)
            } else { Divider().padding(.vertical, 2) }
            ForEach(pages) { page in action(page, page.title, page.symbol) }
        }
    }
}

struct SettingsContent: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var navigation: MainNavigation
    var body: some View {
        VStack(spacing: 8) {
            Picker("Settings", selection: $navigation.configuration) {
                ForEach(MainPage.settings) { page in Text(page.title).tag(page) }
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 440).padding(.top, 16)
            Form {
                switch navigation.configuration {
                case .updates: UpdatesPage(runtime: runtime)
                case .about: AboutPage(runtime: runtime, session: runtime.session)
                default: GeneralPage(runtime: runtime)
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
                .id(navigation.configuration)
                .workspaceChange(navigation.configuration)
        }.tint(CoffeeTheme.accent).onAppear { runtime.refreshPermissions() }
    }
}

struct MainDetailView: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var navigation: MainNavigation
    @AppStorage("privacyMode") private var privacy = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(navigation.page == .general ? "Settings" : navigation.page.title).font(.title2.weight(.semibold))
                Spacer()
                Button { runtime.privacyMode.toggle() } label: {
                    Label(privacy ? "Privacy on" : "Privacy", systemImage: privacy ? "eye.slash.fill" : "eye")
                }.help("Conceal identifying details")
                Button { navigation.palette = true } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                        Text("Search")
                        Spacer()
                        Text("⌘K").font(.caption.weight(.medium))
                    }
                    .foregroundStyle(.secondary).padding(.horizontal, 9)
                    .frame(width: 148, height: 26)
                    .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Search pages and commands")
            }.padding(.horizontal, 22).padding(.vertical, 10)
            if let notice = runtime.notice {
                NoticeBanner(text: privacy ? "A Barista setting needs attention." : notice,
                             actionTitle: runtime.noticePane.map { _ in "Open System Settings" },
                             action: { if let pane = runtime.noticePane { runtime.openSystemSettings(pane) } }) { runtime.notice = nil }
                    .padding(.horizontal, 22).padding(.vertical, 6)
            }
            ZStack {
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .disabled(runtime.isPreview && [.agents, .notifications, .schedule, .general].contains(navigation.page))
                    .id(navigation.page)
                    .transition(reduceMotion ? .identity : .opacity)
            }
            .workspaceChange(navigation.page)
        }
        .background(CoffeeTheme.canvas)
        .tint(CoffeeTheme.accent)
        .transaction { if reduceMotion { $0.disablesAnimations = true; $0.animation = nil } }
        .overlay(alignment: .bottom) {
            if runtime.confirmation != nil && !privacy && !navigation.palette {
                Label(runtime.confirmation ?? "", systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule()).shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .padding(14).allowsHitTesting(false)
            }
        }
        .workspaceChange(runtime.confirmation)
        .disabled(navigation.palette)
        .accessibilityHidden(navigation.palette)
        .overlay {
            if navigation.palette {
                Color.black.opacity(0.22).contentShape(Rectangle()).onTapGesture { navigation.palette = false }
                WorkspaceCommands(runtime: runtime, navigation: navigation)
                    .padding(18).transition(.opacity)
            }
        }
        .workspaceChange(navigation.palette)
        .onAppear { runtime.refreshPermissions(); runtime.refreshAgentStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            runtime.refreshPermissions()
            runtime.refreshAgentStatus()
        }
    }

    @ViewBuilder private var content: some View {
        switch navigation.page {
        case .general, .updates, .about: SettingsContent(runtime: runtime, navigation: navigation)
        case .dashboard: DashboardView(runtime: runtime, session: runtime.session, navigation: navigation)
        case .mac: SystemView(runtime: runtime)
        case .limits: InsightsView(runtime: runtime)
        case .sessions: SessionInspector(session: runtime.session, navigation: navigation)
        case .prompts:
            if #available(macOS 14.0, *) { PromptsView() }
            else { Text("Prompts needs macOS 14 or later.").foregroundStyle(.secondary) }
        case .history, .projects, .models, .usage, .spend:
            AnalyticsView(runtime: runtime, navigation: navigation)
        default:
            Form {
                switch navigation.page {
                case .agents: AgentsPage(runtime: runtime)
                case .schedule: SchedulePage(runtime: runtime)
                case .notifications: NotificationsPage(runtime: runtime)
                case .battery: BatteryPage(runtime: runtime, session: runtime.session)
                default: EmptyView()
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
        }
    }
}

private struct WorkspaceCommands: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var navigation: MainNavigation
    @AppStorage("privacyMode") private var privacy = false
    @State private var search = ""
    @State private var selected = 0
    @FocusState private var typing: Bool
    private struct Action {
        let title: String
        let symbol: String
        let perform: () -> Void
        init(_ title: String, _ symbol: String, perform: @escaping () -> Void) {
            self.title = title; self.symbol = symbol; self.perform = perform
        }
    }

    private var actions: [Action] {
        var items = MainPage.allCases.map { page in
            Action(page == .general ? "Settings" : page.title, page.symbol) { navigation.show(page) }
        }
        items += [
            Action("Keep awake for 15 minutes", "timer") { runtime.startManual(seconds: 900) },
            Action("Keep awake for 1 hour", "timer") { runtime.startManual(seconds: 3600) },
            Action("Keep awake until stopped", "infinity") { runtime.startManual(seconds: nil) },
            Action("Stop my timer", "stop.circle") { runtime.session.stopManual() },
            Action("Toggle privacy mode", "eye.slash") { runtime.privacyMode.toggle() },
            Action("Refresh usage", "arrow.clockwise") { runtime.refreshLimits() }
        ]
        if !privacy {
            for project in runtime.usage?.periods.first(where: { $0.period == .all })?.projects ?? [] {
                items.append(Action(project.name, "folder") {
                    navigation.drillIn(.all)
                    navigation.query.project = project.project ?? ""
                    navigation.page = .projects
                })
            }
            for lease in runtime.session.sessions {
                items.append(Action(lease.title, "clock") { navigation.sessionID = lease.id; navigation.page = .sessions })
            }
        }
        let terms = search.split(whereSeparator: \.isWhitespace).map(String.init)
        return items.filter { item in terms.allSatisfy { item.title.localizedCaseInsensitiveContains($0) } }
    }

    var body: some View {
        let choices = actions
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search pages, projects and commands", text: $search)
                    .textFieldStyle(.plain).font(.title3).focused($typing)
                    .onChange(of: search) { _ in selected = 0 }
                    .onSubmit { if choices.indices.contains(selected) { run(choices[selected]) } }
                Button("Esc") { navigation.palette = false }
                    .controlSize(.small).keyboardShortcut(.cancelAction)
            }.padding(15)
            Divider()
            if choices.isEmpty {
                Text("No matches. Try a page name or a command.").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(choices.indices, id: \.self) { i in
                                let choice = choices[i]
                                Button { run(choice) } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: choice.symbol).foregroundStyle(CoffeeTheme.accent).frame(width: 20)
                                        Text(choice.title).lineLimit(1)
                                        Spacer()
                                        if selected == i { Image(systemName: "return").foregroundStyle(.secondary) }
                                    }
                                    .padding(.horizontal, 10).frame(height: 33)
                                    .background(CoffeeTheme.accent.opacity(selected == i ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 7))
                                    .contentShape(Rectangle())
                                }
                                .id(i).buttonStyle(.plain).accessibilityAddTraits(selected == i ? .isSelected : [])
                                .onHover { over in if over { selected = i } }
                            }
                        }.padding(7)
                    }
                    .onChange(of: selected) { value in proxy.scrollTo(value) }
                }
            }
        }
        .frame(maxWidth: 500, maxHeight: 364)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
        .shadow(color: .black.opacity(0.2), radius: 16, y: 6)
        // The page behind gives up focus as the palette appears, so ask for it afterwards.
        .onAppear { DispatchQueue.main.async { typing = true } }
        .onReceive(navigation.moveSelection) { offset in
            guard !choices.isEmpty else { return }
            selected = min(choices.count - 1, max(0, selected + offset))
        }
        .onChange(of: privacy) { _ in search = ""; selected = 0 }
    }

    private func run(_ item: Action) {
        navigation.palette = false
        item.perform()
    }
}
