import AppKit
import SwiftUI
@testable import BaristaCore

final class NoPower: PowerAsserting {
    func activate(keepDisplayAwake: Bool) {}
    func deactivate() {}
}

@main struct ScreenChecks {
    @MainActor static func main() throws {
        guard ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"]?.hasSuffix("/screen-fixture") == true else { fatalError("Run Tests/screens.sh") }
        _ = NSApplication.shared
        UserDefaults.standard.set(false, forKey: "compactPanel")
        let nav = MainNavigation()
        let now = Date()
        var index = UsageIndex()
        for i in 0...159 {
            let date = now.addingTimeInterval(-Double(i) * 1800)
            let value = (i * 109236) % 20000
            let project = "/demo/workspace-\(i % 3)"
            let agent = i % 3 == 0 ? UsageAgent.codex : UsageAgent.claude
            index.events.append(.init(agent: agent, project: project, model: agent == .codex ? "gpt-5.4-mini" : "claude-opus-5-5", session: String(i % 13), date: date, tokens: value, reads: 58, input: 45, cost: Double(value) / 32000))
            index.runs.append(.init(agent: agent, project: project, start: Int(date.timeIntervalSince1970) - 1040, end: Int(date.timeIntervalSince1970)))
        }
        let limits = [PlanLimits(agent: .claude, name: "Claude", source: nil, observedAt: now, credits: nil, windows: [LimitWindow(id: "weekly", label: "Weekly", windowMinutes: 10080, usedPercent: 48, resetsAt: now.addingTimeInterval(3600), reset: false)])]
        var period = PeriodUsage(period: .today, start: now, agents: [])
        period.projects = (0..<3).map { i in ProjectUsage(project: "/demo/workspace-\(i)", name: "workspace-\(i)", totals: .init(activeSeconds: 4200, estimatedCost: 2.34), agents: [], days: [], modelOrder: []) }
        let report = UsageReport(generatedAt: now, periods: [period], limits: limits, index: index)
        let interactive = CommandLine.arguments.contains("--preview")
        if #available(macOS 14.0, *) { try checkPromptScrolling(interactive) }
        let session = AwakeSession(power: NoPower(), schedulesTimer: interactive, batteryProvider: { nil })
        let metrics = SystemMetrics(cpuPercent: 23, memoryUsed: 9 << 30, memoryTotal: 24 << 30,
                                    diskFree: 140 << 30, diskTotal: 512 << 30, thermal: "nominal", uptime: 30211,
                                    load: [1.1, 1.3, 1.5], cores: 10, gpuPercent: 8)
        let runtime = AppRuntime(preview: (session, report, metrics))
        if !interactive {
            precondition(!VendorLogo.available, "Use the unbranded screen runner")
            try renderPanel(runtime, name: "idle", height: 450)
        }
        for i in 1...4 {
            let lease = try runtime.session.acquire(title: ["Claude Code · workspace-0", "Codex · workspace-1", "Grok Build · workspace-2", "Copilot · workspace-1"][i-1], source: .agent, duration: 3600)
            _ = try runtime.session.heartbeat(id: lease.id, seconds: 3600, progress: Double(i)/5)
        }
        runtime.session.refresh()
        if interactive {
            let delegate = PreviewDelegate(runtime: runtime)
            NSApp.delegate = delegate
            NSApp.setActivationPolicy(.regular)
            withExtendedLifetime(delegate) { NSApp.run() }
            return
        }
        try renderPanel(runtime, name: "active", height: 574)
        UserDefaults.standard.set(true, forKey: "compactPanel")
        try renderPanel(runtime, name: "compact", height: 240)
        try checkWindow(runtime)
        for width in [820, 1040] {
            let h = width == 820 ? 540 : 760
            let view = HStack(spacing: 0) {
                MainSidebar(runtime: runtime, navigation: nav).frame(width: 202)
                Divider()
                MainDetailView(runtime: runtime, navigation: nav)
            }.frame(width: CGFloat(width), height: CGFloat(h)).background(Color(nsColor: .windowBackgroundColor))
            let host = NSHostingView(rootView: view)
            let rect = NSRect(x: 0, y: 0, width: width, height: h)
            let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: width == 820 ? .aqua : .darkAqua)
            window.contentView = host
            window.setContentSize(rect.size)
            for page in [MainPage.dashboard, .history, .sessions, .spend, .models, .notifications, .general] {
                nav.page = page
                nav.query = UsageQuery(range: .seven)
                RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                window.display()
                host.layoutSubtreeIfNeeded()
                precondition(host.bounds.size == rect.size)
                let bmp = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: bmp)
                let url = URL(fileURLWithPath: ".build/screens/\(page.rawValue)-\(width).png")
                try bmp.representation(using: .png, properties: [:])!.write(to: url)
                print(page, width, host.bounds)
            }
            window.orderOut(nil)
        }
    }

    @MainActor static func checkWindow(_ runtime: AppRuntime) throws {
        let controller = MainWindowController(runtime: runtime)
        controller.show(page: .dashboard, bringToFront: false)
        let window = controller.window!
        window.appearance = NSAppearance(named: .darkAqua)
        let target = NSSize(width: 780, height: 400)
        window.alphaValue = 0
        window.orderBack(nil)
        window.setContentSize(target)
        for page in MainPage.allCases {
            controller.show(page: page, bringToFront: false)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            window.display()
            let view = window.contentView!
            view.layoutSubtreeIfNeeded()
            print("Window", page, view.bounds.size, "minimum", window.contentMinSize)
            precondition(window.contentMinSize.height <= target.height && window.minSize.height <= target.height + 35)
            precondition(window === controller.window && view.bounds.height <= target.height + 1, "Window grew on \(page)")
            if MainPage.settings.contains(page) {
                precondition(controller.navigation.page == .general && controller.navigation.configuration == page,
                             "Settings must stay in the main window")
            }
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/screens/\(page.rawValue)-short.png"))
        }
        controller.navigation.palette = true
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let view = window.contentView!
        precondition(view.bounds.height <= target.height + 1)
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/screens/search-short.png"))
        controller.navigation.palette = false
        window.close()
    }

    @available(macOS 14.0, *)
    @MainActor static func checkPromptScrolling(_ interactive: Bool) throws {
        guard UsageLocations.dataDirectory.path.hasSuffix("/screen-fixture") else { fatalError("Use a synthetic data directory") }
        let folder = UsageLocations.dataDirectory
        let url = folder.appendingPathComponent("prompts.jsonl")
        let now = Date()
        var rows = Data()
        for n in 0..<236 {
            let item = ["date": now.addingTimeInterval(Double(n - 236)).ISO8601Format(),
                        "agent": HookAgent.allCases[n % 5].rawValue, "project": "Example", "text": "Review task \(n)"]
            rows.append(try JSONEncoder().encode(item))
            rows.append(10)
        }
        try rows.write(to: url, options: .atomic)
        if interactive { return }
        let host = NSHostingView(rootView: PromptsView().frame(width: 820, height: 540).background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 540), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        func table(in view: NSView) -> NSTableView? {
            if let t = view as? NSTableView { return t }
            for child in view.subviews { if let t = table(in: child) { return t } }
            return nil
        }
        for expected in [100, 200, 236] {
            for _ in 0..<30 {
                RunLoop.current.run(until: Date().addingTimeInterval(0.06))
                window.display()
                host.layoutSubtreeIfNeeded()
                if table(in: host)?.numberOfRows == expected { break }
            }
            guard let list = table(in: host), list.numberOfRows == expected else {
                throw CocoaError(.coderReadCorrupt, userInfo: [NSLocalizedDescriptionKey: "Expected \(expected) rows, saw \(table(in: host)?.numberOfRows ?? 0)"])
            }
            print("Prompt table rows", list.numberOfRows)
            if expected == 100 {
                let image = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
                host.cacheDisplay(in: host.bounds, to: image)
                try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/screens/prompts.png"))
            }
            list.scrollRowToVisible(expected - 1)
        }
        window.orderOut(nil)
    }

    @MainActor static func renderPanel(_ runtime: AppRuntime, name: String, height: CGFloat) throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let variant = appearance == .aqua ? "light" : "dark"
            try renderPanel(runtime, name: name + "-" + variant, height: height, appearance: appearance)
        }
    }

    @MainActor static func renderPanel(_ runtime: AppRuntime, name: String, height: CGFloat, appearance: NSAppearance.Name) throws {
        let host = NSHostingView(rootView: CoffeePopover(runtime: runtime).background(Color(nsColor: .windowBackgroundColor)))
        let size = host.fittingSize
        precondition(size.width == 360 && size.height == height, "Unexpected panel size \(size)")
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        window.display()
        host.layoutSubtreeIfNeeded()
        let image = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: image)
        let path = URL(fileURLWithPath: ".build/screens/panel-\(name).png")
        try image.representation(using: .png, properties: [:])!.write(to: path)
        window.orderOut(nil)
    }
}

/// Interactive preview runs in a separate bundle, with synthetic hooks, no IPC and no power requests.
@MainActor
private final class PreviewDelegate: NSObject, NSApplicationDelegate {
    let runtime: AppRuntime
    let controller: MainWindowController
    private let panel = NSPopover()
    private var item: NSStatusItem?
    init(runtime: AppRuntime) {
        self.runtime = runtime
        controller = MainWindowController(runtime: runtime)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let commands = NSMenu()
        commands.addItem(withTitle: "Preview panel", action: #selector(togglePanel), keyEquivalent: "p").target = self
        commands.addItem(withTitle: "Show Dashboard", action: #selector(showDashboard), keyEquivalent: "d").target = self
        commands.addItem(withTitle: "Quit Preview", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(withTitle: "Barista Preview", action: nil, keyEquivalent: "").submenu = commands
        NSApp.mainMenu = menu
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        item.button?.title = " Preview"
        item.button?.image = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "Barista preview")
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        let host = NSHostingController(rootView: CoffeePopover(runtime: runtime))
        host.sizingOptions = [.preferredContentSize]
        panel.contentViewController = host
        panel.behavior = .transient
        runtime.onShowDashboard = { [weak self] in self?.showDashboard() }
        runtime.onShowUsage = { [weak self] tab in self?.panel.close(); self?.controller.show(tab: tab) }
        runtime.onShowSettings = { [weak self] in self?.controller.show(page: .general) }
        showDashboard()
    }
    @objc func togglePanel() {
        guard let button = item?.button else { return }
        if panel.isShown { panel.close() }
        else { panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
    }
    @objc func showDashboard() {
        panel.close()
        controller.show(page: .dashboard)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
