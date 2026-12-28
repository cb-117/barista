import AppKit
import BaristaCore
import Combine
import SwiftUI

@main
struct BaristaApp {
    @MainActor static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let runtime = AppRuntime()
    private var item: NSStatusItem?
    private let popover = NSPopover()
    /// Dashboard, usage, and settings: one window.
    private lazy var mainWindow = MainWindowController(runtime: runtime)
    private var observation: AnyCancellable?
    private var wakeObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let mainMenu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(action("Settings…", key: ",") { [weak self] in self?.runtime.onShowSettings?() })
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Barista", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        mainMenu.addItem(withTitle: "Barista", action: nil, keyEquivalent: "").submenu = appMenu
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        mainMenu.addItem(withTitle: "File", action: nil, keyEquivalent: "").submenu = fileMenu
        NSApp.mainMenu = mainMenu

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.item = item
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        let controller = NSHostingController(rootView: CoffeePopover(runtime: runtime))
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = true
        runtime.onAppearanceChange = { [weak self] in self?.updateStatus() }
        runtime.onShowPanel = { [weak self] in self?.showPanel() }
        runtime.onShowUsage = { [weak self] tab in
            self?.popover.performClose(nil)
            // Only the panel's token count opens Projects, and it counts today.
            if tab == .projects { self?.mainWindow.navigation.drillIn(.today) }
            self?.mainWindow.show(tab: tab)
        }
        runtime.onShowWeek = { [weak self] start in
            self?.mainWindow.navigation.week(from: start)
            self?.mainWindow.show(page: .history)
        }
        runtime.onShowDashboard = { [weak self] in
            self?.popover.performClose(nil)
            self?.mainWindow.show(page: .dashboard)
        }
        runtime.onShowSettings = { [weak self] in
            self?.popover.performClose(nil)
            self?.mainWindow.show(page: .general)
        }
        observation = runtime.session.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in
                self?.updateStatus()
                self?.runtime.publishWidgetSnapshot()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.runtime.session.refresh()
                self?.runtime.checkForUpdatesIfDue()
            }
        }
        runtime.start()
        updateStatus()
        // `--usage overview|projects|history` opens Usage & Limits on that tab (handy for screenshots and support).
        if let index = CommandLine.arguments.firstIndex(of: "--usage"), index + 1 < CommandLine.arguments.count,
           let tab = UsageTab.allCases.first(where: { $0.title.lowercased() == CommandLine.arguments[index + 1] }) {
            DispatchQueue.main.async { [weak self] in self?.mainWindow.show(tab: tab) }
        }
        if CommandLine.arguments.contains("--dashboard") {
            DispatchQueue.main.async { [weak self] in self?.mainWindow.show(page: .dashboard) }
        } else if !CommandLine.arguments.contains("--background") && !launchedAsLoginItem {
            DispatchQueue.main.async { [weak self] in self?.showPanel() }
        }
    }
    /// Fallback for when the app itself is the login item (the helper passes --background).
    private var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == AEKeyword(keyAELaunchedAsLogInItem)
    }
    /// barista://start?minutes=N (0 or absent = until stopped), barista://stop, barista://panel, barista://usage, barista://settings, barista://dashboard.
    /// Widgets and notifications use these; the app does the work, so every power assertion stays here.
    func application(_ application: NSApplication, open urls: [URL]) {
        for link in urls.compactMap(BaristaLink.init) {
            switch link {
            // A widget can be out of date. Never replace a timer that is already running.
            case .start(let seconds): if runtime.session.manualSession == nil { runtime.session.start(duration: seconds) }
            case .stop: runtime.session.stopManual()
            case .usage: runtime.onShowUsage?(.overview)
            case .panel: showPanel()
            case .settings: mainWindow.show(page: .general)
            case .dashboard: mainWindow.show(page: .dashboard)
            }
        }
    }
    func applicationWillTerminate(_ notification: Notification) { runtime.shutdown() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    /// Opening Barista again (Finder, Spotlight, Launchpad, or the Dock icon) opens the full app.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        popover.performClose(nil)
        mainWindow.show(page: .dashboard)
        return true
    }

    /// What the status item last showed, so unchanged updates skip rebuilding the image and text.
    private var shownStatus: [String]?
    private func updateStatus() {
        guard let button = item?.button else { return }
        let active = runtime.session.isActive
        let agents = runtime.session.sessions.filter { $0.source == .agent }.count
        let peak = runtime.usage?.limits.flatMap(\.windows).filter(\.isPlanWindow).map(\.usedPercent).max()
        let percent = peak.map { "\($0 >= 95 ? "! " : "")\(Int($0.rounded()))%" }
        let clock = active ? runtime.session.menuBarCountdown : nil
        let count = agents > 0 ? "\(agents) AI" : nil
        let details: [String?] = switch runtime.menuDetail {
        case "agents": [count]
        case "capacity": [percent]
        case "combined": [runtime.session.manualSession == nil ? nil : clock, count, percent]
        default: [clock]
        }
        let title = runtime.showCountdown ? details.compactMap { $0 }.map { " " + $0 }.joined() : ""
        let tip: String
        if runtime.privacyMode {
            tip = active ? "Barista · Awake" : "Barista · Resting"
        } else if runtime.clickToToggle {
            let state = runtime.session.manualSession != nil ? "Awake · Click to stop your timer" : "Click to keep your Mac awake"
            let others = runtime.session.sessions.filter { $0.source != .manual }.map(\.title)
            tip = ([state] + others).joined(separator: " · ") + "\nOption-click for the panel. Right-click for timers."
        } else {
            tip = active ? runtime.session.sessions.map(\.title).joined(separator: " · ") : "Barista · Right-click for quick timers"
        }
        // Turning one-click mode off mid-pour settles the cup right away.
        if cupTimer != nil, !runtime.clickToToggle { setCupLevel(active ? 1 : 0) }
        let status = [active ? "1" : "0", title, tip, "\(runtime.session.sessions.count)"]
        guard status != shownStatus else { return }
        let wasActive = shownStatus.map { $0[0] == "1" }
        shownStatus = status
        // Animate state changes, including leases started through hooks.
        // Other updates (title, tooltip, session count) leave a pour in progress alone.
        if wasActive != active {
            if wasActive != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                animateCup(to: active ? 1 : 0)
            } else {
                setCupLevel(active ? 1 : 0)
            }
        } else if cupTimer == nil, cupLevel != (active ? 1 : 0) {
            setCupLevel(active ? 1 : 0)
        }
        // A fixed square keeps the cup (and every icon to its left) from shifting; only the optional
        // countdown widens it.
        item?.length = title.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        button.title = title
        button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        button.toolTip = tip
        button.setAccessibilityLabel(active ? "Barista, \(runtime.session.sessions.count) awake sessions" : "Barista, resting")
    }

    // MARK: Cup fill animation

    /// How full the menu-bar cup is drawn, from 0 (empty) to 1 (full).
    private var cupLevel: CGFloat = 0
    private var cupTimer: Timer?

    private func setCupLevel(_ level: CGFloat) {
        cupTimer?.invalidate()
        cupTimer = nil
        drawCup(level)
    }
    private func drawCup(_ level: CGFloat) {
        cupLevel = level
        item?.button?.image = CupIcon.image(level: level)
    }
    /// Raises or lowers the coffee from wherever it is now: 0.6 s to fill, a little less to drain.
    private func animateCup(to target: CGFloat) {
        cupTimer?.invalidate()
        let start = cupLevel, began = CACurrentMediaTime()
        let duration = (target > start ? 0.6 : 0.45) * abs(target - start)
        guard duration > 0 else { return setCupLevel(target) }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let t = min(1, (CACurrentMediaTime() - began) / duration)
                let eased = t * t * (3 - 2 * t) // ease in and out
                // Reduce Motion turned on mid-pour finishes it at once.
                if t >= 1 || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { self.setCupLevel(target) }
                else { self.drawCup(start + (target - start) * eased) }
            }
        }
        // .common keeps it running while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        cupTimer = timer
    }
    /// Watches a press on the cup: released within `holdDelay` is a click, still down after it is a hold.
    /// Polls the mouse button instead of waiting for mouse-up, which the menu bar doesn't always deliver.
    private var pressTimer: Timer?
    private static let holdDelay: TimeInterval = 0.4

    /// Click: the panel (or, in one-click mode, keep awake on and off). Press and hold, or Option-click:
    /// the other one. Right-click or Control-click: quick timers.
    @objc private func statusItemClicked() {
        // VoiceOver and other accessibility clicks arrive without a mouse event: treat them as a click.
        guard let event = NSApp.currentEvent, [.leftMouseDown, .rightMouseDown].contains(event.type) else { return runPrimary() }
        if event.type == .rightMouseDown || event.modifierFlags.contains(.control) { showQuickMenu(); return }
        if event.modifierFlags.contains(.option) { runAlternate(); return }
        pressTimer?.invalidate()
        let began = Date()
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let down = NSEvent.pressedMouseButtons & 1 == 1
                if !down {
                    self.pressTimer?.invalidate()
                    self.runPrimary()
                } else if Date().timeIntervalSince(began) >= Self.holdDelay {
                    self.pressTimer?.invalidate()
                    self.runAlternate()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pressTimer = timer
    }
    private func runPrimary() {
        if runtime.clickToToggle {
            popover.performClose(nil)
            // Couldn't start (battery protection, say): open the panel so the reason shows.
            if !runtime.quickToggle() { showPanel() }
        } else {
            togglePanel()
        }
    }
    private func runAlternate() {
        if runtime.clickToToggle { togglePanel() } else { runtime.toggleManual() }
    }
    private func togglePanel() {
        if popover.isShown { popover.performClose(nil) } else { showPanel() }
    }
    /// The right-click menu: what's keeping the Mac awake, one-click timers, then windows.
    /// Each item says what it does; headers and symbols group them like system menus.
    private func showQuickMenu() {
        guard let item, let button = item.button else { return }
        popover.performClose(nil)
        let session = runtime.session
        session.refresh()
        let menu = NSMenu()
        menu.autoenablesItems = false

        if let manual = session.manualSession {
            menu.addItem(header(manual.expiresAt == nil ? "Your timer · Until you stop it" : "Your timer · \(session.menuBarCountdown) left"))
            if manual.expiresAt != nil {
                for (title, seconds) in [("Add 15 Minutes", 900.0), ("Add 1 Hour", 3600.0)] {
                    let add = action(title, symbol: "plus.circle") { session.addTime(seconds) }
                    add.isEnabled = session.canAddTime(seconds)
                    menu.addItem(add)
                }
            }
            menu.addItem(action("Stop Your Timer", symbol: "stop.circle") { session.stopManual() })
        } else {
            menu.addItem(header("Keep your Mac awake for"))
            let timers: [(String, TimeInterval?, String)] = [("15 Minutes", 900, "1"), ("1 Hour", 3600, "2"), ("4 Hours", 14400, "3"), ("Until You Stop It", nil, "0")]
            for (title, seconds, key) in timers {
                let timer = action(title, key: key, symbol: seconds == nil ? "infinity" : "timer") { [weak self] in self?.runtime.startManual(seconds: seconds) }
                timer.keyEquivalentModifierMask = []
                timer.isEnabled = !session.batteryBlocked
                menu.addItem(timer)
            }
            if session.batteryBlocked {
                menu.addItem(note("Battery protection is on. Connect power to start."))
            }
        }

        let tasks = session.sessions.filter { $0.source != .manual }
        if !tasks.isEmpty {
            menu.addItem(.separator())
            menu.addItem(header("Also keeping your Mac awake"))
            for lease in tasks {
                let row = NSMenuItem(title: runtime.privacyMode ? "Private task" : lease.title, action: nil, keyEquivalent: "")
                if !runtime.privacyMode, let vendor = VendorLogo.forSession(lease.title),
                   let image = VendorLogo.image(vendor, dark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)?.copy() as? NSImage {
                    image.size = NSSize(width: 16, height: 16)
                    row.image = image
                } else {
                    row.image = NSImage(systemSymbolName: Self.symbol(for: lease), accessibilityDescription: nil)
                }
                let submenu = NSMenu()
                submenu.addItem(note(runtime.privacyMode ? "Task active" : Self.describe(lease)))
                submenu.addItem(action("Let Mac Sleep (work keeps running)", symbol: "moon") { session.cancel(id: lease.id) })
                row.submenu = submenu
                menu.addItem(row)
            }
        }
        if session.sessions.count > 1 || (session.isActive && session.manualSession == nil) {
            menu.addItem(action("Stop Keeping Awake for Everything", symbol: "stop.circle.fill") { session.stop() })
        }
        if runtime.schedulePausedUntil != nil {
            menu.addItem(action("Resume Scheduled Hours", symbol: "calendar.badge.clock") { [weak self] in self?.runtime.resumeSchedule() })
        }

        menu.addItem(.separator())
        menu.addItem(action("Open Panel", symbol: "cup.and.saucer") { [weak self] in self?.showPanel() })
        menu.addItem(action("Open Barista…", key: "d", symbol: "square.grid.2x2") { [weak self] in self?.mainWindow.show(page: .dashboard) })
        menu.addItem(action("Usage & Limits…", key: "u", symbol: "chart.bar") { [weak self] in self?.mainWindow.show(page: .limits) })
        menu.addItem(action("Projects & History…", key: "h", symbol: "clock.arrow.circlepath") { [weak self] in self?.mainWindow.show(page: .projects) })
        menu.addItem(action("Settings…", key: ",", symbol: "gearshape") { [weak self] in self?.mainWindow.show(page: .general) })
        menu.addItem(.separator())
        let support = NSMenuItem(title: "Support Barista", action: nil, keyEquivalent: "")
        support.image = NSImage(systemSymbolName: "heart", accessibilityDescription: nil)
        support.submenu = NSMenu()
        support.submenu?.addItem(action("Star on GitHub", symbol: "star") { NSWorkspace.shared.open(BaristaVersion.repoPage) })
        support.submenu?.addItem(action("Buy Me a Coffee", symbol: "cup.and.saucer") { NSWorkspace.shared.open(BaristaVersion.supportPage) })
        menu.addItem(support)
        menu.addItem(action("Quit Barista", key: "q", symbol: "power") { NSApp.terminate(nil) })
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }
    private func action(_ title: String, key: String = "", symbol: String? = nil, _ handler: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, keyEquivalent: key, handler: handler)
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return item
    }
    /// A section header: the system style on macOS 14, a disabled item before that.
    private func header(_ title: String) -> NSMenuItem {
        if #available(macOS 14.0, *) { return .sectionHeader(title: title) }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
    private func note(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
    private static func symbol(for lease: CoffeeLease) -> String {
        if lease.isScheduled { return "calendar" }
        switch lease.source {
        case .agent: return "sparkles"
        case .command: return "terminal"
        case .application: return "app.badge.checkmark"
        case .manual: return "timer"
        }
    }
    /// One line on what this task is and how it ends.
    private static func describe(_ lease: CoffeeLease) -> String {
        let kind: String
        if lease.isScheduled { kind = "Scheduled hours" }
        else {
            switch lease.source {
            case .agent: kind = "An agent is working"
            case .command: kind = "A command is running"
            case .application: kind = "Watching an app"
            case .manual: kind = "Your timer"
            }
        }
        if let progress = lease.progress { return "\(kind) · \(Int((progress * 100).rounded()))%" }
        if let message = lease.message, !message.isEmpty { return "\(kind) · \(message)" }
        return kind
    }
    private func showPanel() {
        guard let button = item?.button else { return }
        runtime.session.refresh()
        runtime.panelWillShow.send()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
}
