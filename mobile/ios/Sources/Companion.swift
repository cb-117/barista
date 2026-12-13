import BaristaShared
import Foundation
import Observation
#if os(iOS)
import WidgetKit
#endif

/// One paired computer and what it last reported.
struct Computer: Identifiable, Equatable {
    enum Kind: String { case mac, windows, linux }
    let id: String
    var name: String
    var kind: Kind
    var snapshot: WidgetSnapshot?
    var lastSeen: Date?
    var online: Bool { lastSeen.map { Date().timeIntervalSince($0) < 120 } ?? false }
    var symbol: String {
        switch kind {
        case .mac: "laptopcomputer"
        case .windows: "pc"
        case .linux: "server.rack"
        }
    }
}

/// How the phone reaches computers. The computer sends `WidgetSnapshot`s (the same file the Mac widgets
/// read) and accepts `BaristaLink` commands (the same links widgets and Shortcuts use), so the transport
/// only moves sealed bytes. docs/plans/2026-12-12-mobile-companion-spec.md has the design.
protocol CompanionTransport: Sendable {
    func computers() async throws -> [Computer]
    func send(_ link: BaristaLink, to computer: Computer.ID) async throws
}

/// Shows the app working with made-up computers until a real transport is paired.
actor DemoTransport: CompanionTransport {
    private var timerEnd: Date? = Date().addingTimeInterval(47 * 60)
    func computers() async throws -> [Computer] {
        let now = Date()
        let mac = WidgetSnapshot(
            generatedAt: now, awake: true,
            timer: timerEnd.map { .init(endsAt: $0, indefinite: false) },
            tasks: [.init(id: "a", title: "Claude Code", kind: .agent, endsAt: nil, progress: nil),
                    .init(id: "c", title: "make test", kind: .command, endsAt: nil, progress: 0.64)],
            limits: [.init(agent: "claude", name: "Claude", label: "5-hour", usedPercent: 42, resetsAt: now.addingTimeInterval(7200), pace: "ok"),
                     .init(agent: "claude", name: "Claude", label: "Weekly", usedPercent: 71, resetsAt: now.addingTimeInterval(3 * 86400), pace: "over"),
                     .init(agent: "codex", name: "ChatGPT", label: "Weekly", usedPercent: 8, resetsAt: now.addingTimeInterval(6 * 86400), pace: "ok")],
            today: .init(tokens: 481_000_000, cost: 147, activeSeconds: 8220))
        let pc = WidgetSnapshot(generatedAt: now, awake: false, timer: nil, tasks: [], limits: [])
        return [Computer(id: "mac", name: "Studio Mac", kind: .mac, snapshot: mac, lastSeen: now),
                Computer(id: "pc", name: "Build PC", kind: .windows, snapshot: pc, lastSeen: now.addingTimeInterval(-30))]
    }
    func send(_ link: BaristaLink, to computer: Computer.ID) async throws {
        switch link {
        case .start(let seconds): timerEnd = Date().addingTimeInterval(seconds ?? 8 * 3600)
        case .stop: timerEnd = nil
        default: break
        }
    }
}

@MainActor @Observable
final class CompanionStore {
    var computers: [Computer] = []
    var selectedID: Computer.ID?
    var error: String?
    var isDemo: Bool
    private let transport: CompanionTransport

    init(transport: CompanionTransport = DemoTransport(), isDemo: Bool = true) {
        self.transport = transport
        self.isDemo = isDemo
    }

    var selected: Computer? { computers.first { $0.id == selectedID } ?? computers.first }

    func refresh() async {
        do {
            computers = try await transport.computers()
            if selectedID == nil { selectedID = computers.first?.id }
            error = nil
            saveForWidgets()
        } catch { self.error = error.localizedDescription }
    }

    /// The phone's widgets read the selected computer's last status from the shared App Group.
    private func saveForWidgets() {
        #if os(iOS)
        guard let snapshot = selected?.snapshot,
              let store = WidgetStore.shared(appGroup: Bundle.main.object(forInfoDictionaryKey: "BaristaAppGroup") as? String),
              (try? store.save(snapshot)) == true else { return }
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    func send(_ link: BaristaLink) async {
        guard let id = selected?.id else { return }
        do {
            try await transport.send(link, to: id)
            await refresh()
        } catch { self.error = error.localizedDescription }
    }
}
