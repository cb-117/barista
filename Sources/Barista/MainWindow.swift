import AppKit
import BaristaCore
import Combine
import SwiftUI

/// Every page in the main window's sidebar, in order (⌘1 is the first).
enum MainPage: String, CaseIterable, Identifiable {
    case dashboard, mac, limits, spend, projects, history, prompts
    case general, agents, schedule, notifications, battery, updates, about
    var id: String { rawValue }

    init(_ tab: UsageTab) {
        switch tab {
        case .overview: self = .limits
        case .projects: self = .projects
        case .history: self = .history
        }
    }
    /// The usage tab this page shows, or nil for Dashboard and Settings pages.
    var usageTab: UsageTab? {
        switch self {
        case .limits: .overview
        case .projects: .projects
        case .history: .history
        default: nil
        }
    }
    var title: String {
        switch self {
        case .dashboard: "Dashboard"
        case .mac: "Mac"
        case .limits: "Limits"
        case .spend: "Spend"
        case .prompts: "Prompts"
        case .projects: "Projects"
        case .history: "History"
        case .general: "General"
        case .agents: "Agents"
        case .schedule: "Schedule"
        case .notifications: "Alerts"
        case .battery: "Battery"
        case .updates: "Updates"
        case .about: "About"
        }
    }
    var symbol: String {
        switch self {
        case .dashboard: "square.grid.2x2.fill"
        case .mac: "laptopcomputer"
        case .limits: "gauge.with.dots.needle.67percent"
        case .spend: "dollarsign.circle.fill"
        case .prompts: "text.bubble.fill"
        case .projects: "folder.fill"
        case .history: "chart.bar.fill"
        case .general: "gearshape.fill"
        case .agents: "link"
        case .schedule: "calendar"
        case .notifications: "bell.fill"
        case .battery: "battery.75percent"
        case .updates: "arrow.down.circle.fill"
        case .about: "info.circle.fill"
        }
    }
    /// The colored tile behind the symbol, as in System Settings.
    var color: Color {
        switch self {
        case .dashboard: CoffeeTheme.accent
        case .mac: .gray
        case .limits: .orange
        case .spend: .mint
        case .prompts: .cyan
        case .projects: .blue
        case .history: .teal
        case .general: .gray
        case .agents: .purple
        case .schedule: .red
        case .notifications: .pink
        case .battery: .green
        case .updates: .indigo
        case .about: .brown
        }
    }
    /// A sentence under the page title.
    var subtitle: String {
        switch self {
        case .dashboard: "Your timer, what’s keeping your Mac awake, and today at a glance."
        case .mac: "CPU, GPU, memory, network, storage, and battery, live."
        case .limits: "How much of each plan you’ve used, and when it resets."
        case .spend: "Estimated cost and tokens by agent, day, and model."
        case .prompts: "What you asked your agents, from their logs on this Mac."
        case .projects: "Time, tokens, and cost per project."
        case .history: "Time per day."
        case .general: "How the menu-bar cup behaves and when Barista opens."
        case .agents: "Keep your Mac awake while coding agents and AI apps work."
        case .schedule: "Keep your Mac awake during set hours."
        case .notifications: "What Barista tells you, and when."
        case .battery: "Protect your battery while keeping awake."
        case .updates: "Stay on the latest Barista."
        case .about: "Version, support, and recent sessions."
        }
    }
    static let overview: [MainPage] = [.dashboard, .mac]
    static let usage: [MainPage] = [.limits, .spend, .projects, .history, .prompts]
    static let settings: [MainPage] = [.general, .agents, .schedule, .notifications, .battery, .updates, .about]
}

@MainActor
final class MainNavigation: ObservableObject {
    @Published var page: MainPage = MainPage(rawValue: UserDefaults.standard.string(forKey: "mainPage") ?? "") ?? .dashboard
    /// The sidebar shrunk to icons only.
    /// The icon-only sidebar is off for now (no toggle); kept so it can come back.
    @Published var compact = false {
        didSet { UserDefaults.standard.set(compact, forKey: "sidebarCompact"); onCompactChange?(compact) }
    }
    var onCompactChange: ((Bool) -> Void)?
}

/// The colored rounded tile with a white symbol, used in the sidebar and page headers.
struct PageIcon: View {
    let page: MainPage
    var size: CGFloat = 24
    var body: some View {
        Image(systemName: page.symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(page.color.gradient, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 0.5, y: 0.5)
    }
}

struct MainSidebar: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var navigation: MainNavigation

    var body: some View {
        // Only a click or key press changes the page: List can write a selection on its own while it lays out.
        List(selection: Binding(get: { navigation.page }, set: { page in
            guard let page, let event = NSApp.currentEvent,
                  [.leftMouseDown, .leftMouseUp, .keyDown].contains(event.type) else { return }
            navigation.page = page
        })) {
            Section { rows(MainPage.overview) }
            Section(navigation.compact ? "" : "Usage") { rows(MainPage.usage) }
            Section(navigation.compact ? "" : "Settings") { rows(MainPage.settings) }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top) {
            HStack(spacing: 8) {
                if !navigation.compact {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Barista").font(.headline)
                        HStack(spacing: 4) {
                            Circle().fill(runtime.session.isActive ? Color.green : Color.secondary.opacity(0.5)).frame(width: 6, height: 6)
                            Text(runtime.session.isActive ? "Awake" : "Resting").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
            }
            .padding(.horizontal, navigation.compact ? 0 : 14).padding(.top, 2).padding(.bottom, 4)
        }
    }

    private func rows(_ pages: [MainPage]) -> some View {
        ForEach(pages) { page in
            HStack(spacing: 10) {
                // Monochrome in the sidebar: color stays in the app logo and the pages.
                Image(systemName: page.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(navigation.page == page ? Color.primary : Color.secondary)
                    .frame(width: 20)
                    .overlay(alignment: .topTrailing) {
                        if page == .agents, runtime.agentsNeedingAttention > 0, navigation.compact {
                            Circle().fill(.orange).frame(width: 8, height: 8).offset(x: 3, y: -3)
                        }
                    }
                if !navigation.compact {
                    Text(page.title)
                    Spacer(minLength: 0)
                    if page == .agents, runtime.agentsNeedingAttention > 0 {
                        Text("\(runtime.agentsNeedingAttention)").font(.caption2.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 1).background(.orange, in: Capsule())
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: navigation.compact ? .center : .leading)
            .padding(.vertical, 2)
            .help(page.title)
            .tag(page)
        }
    }
}

/// Dashboard and Settings pages, each with a large header like System Settings.
struct MainDetailView: View {
    @ObservedObject var runtime: AppRuntime
    @ObservedObject var session: AwakeSession
    @ObservedObject var navigation: MainNavigation

    var body: some View {
        Group {
            if navigation.page == .dashboard {
                DashboardView(runtime: runtime, session: session)
            } else if navigation.page == .mac {
                SystemView(runtime: runtime)
            } else if navigation.page == .prompts {
                if #available(macOS 14.0, *) { PromptsView() } else { Text("Prompts needs macOS 14 or later.").foregroundStyle(.secondary) }
            } else if navigation.page == .spend {
                InsightsView(runtime: runtime, mode: .spend, showTab: { navigation.page = MainPage($0) })
            } else {
                VStack(spacing: 0) {
                HStack(spacing: 14) {
                    PageIcon(page: navigation.page, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(navigation.page.title).font(.title2.weight(.semibold))
                        Text(navigation.page.subtitle).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 2)
                .frame(maxWidth: 660)
                .frame(maxWidth: .infinity)
                Form {
                    if let notice = runtime.notice {
                        Section {
                            NoticeBanner(text: notice, actionTitle: runtime.noticePane.map { _ in "Open System Settings" },
                                         action: { if let pane = runtime.noticePane { runtime.openSystemSettings(pane) } }) { runtime.notice = nil }
                        }
                    }
                    switch navigation.page {
                    case .general: GeneralPage(runtime: runtime)
                    case .agents: AgentsPage(runtime: runtime)
                    case .schedule: SchedulePage(runtime: runtime)
                    case .notifications: NotificationsPage(runtime: runtime)
                    case .battery: BatteryPage(runtime: runtime, session: session)
                    case .updates: UpdatesPage(runtime: runtime)
                    case .about: AboutPage(runtime: runtime, session: session)
                    default: EmptyView()
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                }
            }
        }
        .tint(CoffeeTheme.accent)
        .onAppear {
            runtime.refreshPermissions()
            runtime.refreshAgentStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            runtime.refreshPermissions()
            runtime.refreshAgentStatus()
        }
    }
}
