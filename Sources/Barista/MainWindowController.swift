import AppKit
import BaristaCore
import SwiftUI

/// Preserve existing notification, CLI and menu routes.
enum UsageTab: String, CaseIterable {
    case overview, projects, history
    var title: String { rawValue.capitalized }
}

@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let runtime: AppRuntime
    private(set) var window: NSWindow?
    let navigation = MainNavigation()
    private var refresh: Timer?
    private var keyMonitor: Any?

    init(runtime: AppRuntime) {
        self.runtime = runtime
        super.init()
    }

    func show(tab requested: UsageTab? = nil) {
        switch requested {
        case .overview: show(page: .limits)
        case .projects: show(page: .projects)
        case .history: show(page: .history)
        case nil: show(page: navigation.page.analytics ? navigation.page : .limits)
        }
    }

    func show(page: MainPage, bringToFront: Bool = true) {
        if bringToFront {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        navigation.show(page)
        if window == nil { build() }
        runtime.refreshUsage(force: true)
        if bringToFront { window?.makeKeyAndOrderFront(nil) }
        if refresh == nil {
            let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.runtime.refreshUsage() }
            }
            timer.tolerance = 10
            RunLoop.main.add(timer, forMode: .common)
            refresh = timer
        }
    }

    private func build() {
        let split = NSSplitViewController()
        // Scrollable panes must not propagate the full height of a Form or Table
        // into the window's live resize limits as pages change.
        func pane<Content: View>(_ content: Content) -> NSHostingController<Content> {
            let host = NSHostingController(rootView: content)
            host.sizingOptions = []
            host.view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            return host
        }
        split.splitView.dividerStyle = .thin
        let sidebar = NSSplitViewItem(sidebarWithViewController: pane(MainSidebar(runtime: runtime, navigation: navigation)))
        sidebar.canCollapse = false
        navigation.onCompactChange = { [weak sidebar] compact in
            let width: CGFloat = compact ? 64 : 202
            sidebar?.minimumThickness = 0
            sidebar?.maximumThickness = width
            sidebar?.minimumThickness = width
        }
        navigation.onCompactChange?(navigation.compact)
        split.addSplitViewItem(sidebar)
        let detail = MainDetailView(runtime: runtime, navigation: navigation)
        split.addSplitViewItem(NSSplitViewItem(viewController: pane(detail)))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = runtime.isPreview ? "Barista Preview · Sample data" : "Barista"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(CoffeeTheme.canvas)
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1040, height: 760))
        window.contentMinSize = NSSize(width: 780, height: 390)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.toolbarStyle = .unified
        window.center()
        if !runtime.isPreview { window.setFrameAutosaveName("BaristaMainWindow") }
        self.window = window

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window?.isKeyWindow == true else { return event }
            if self.navigation.palette && event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                switch event.keyCode {
                case 53: self.navigation.palette = false
                case 125: self.navigation.moveSelection.send(1)
                case 126: self.navigation.moveSelection.send(-1)
                default: return event
                }
                return nil
            }
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  let key = event.charactersIgnoringModifiers else { return event }
            if key == "k" || key == "f" { self.navigation.palette.toggle() }
            else if key == "0" { self.navigation.compact.toggle() }
            else if let digit = Int(key), (1...9).contains(digit) { self.navigation.show(MainPage.destinations[digit - 1]) }
            else { return event }
            return nil
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === window {
            refresh?.invalidate()
            refresh = nil
            navigation.palette = false
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
            window = nil
            if !runtime.isPreview { NSApp.setActivationPolicy(.accessory) }
        }
    }
}
