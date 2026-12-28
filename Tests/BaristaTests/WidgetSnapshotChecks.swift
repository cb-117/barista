@testable import BaristaCore
import Foundation

/// What the widgets show: your own timer, tasks, and plan limits, and that the file only changes when they do.
func widgetSnapshotChecks() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func lease(_ id: String, _ source: SessionSource, ends: TimeInterval?, title: String = "Task", progress: Double? = nil, scheduled: Bool? = nil) -> CoffeeLease {
        let iso = ISO8601DateFormatter()
        var json: [String: Any] = ["id": id, "title": title, "source": source.rawValue, "startedAt": iso.string(from: now.addingTimeInterval(-60)),
                                   "keepDisplayAwake": false, "lastHeartbeat": iso.string(from: now)]
        if let ends { json["expiresAt"] = iso.string(from: now.addingTimeInterval(ends)) }
        if let progress { json["progress"] = progress }
        if let scheduled { json["scheduled"] = scheduled }
        return try! CoffeeJSON.decoder().decode(CoffeeLease.self, from: JSONSerialization.data(withJSONObject: json))
    }

    let resting = WidgetSnapshot.make(sessions: [], limits: [], now: now)
    precondition(!resting.awake && resting.timer == nil && resting.tasks.isEmpty, "Nothing running means resting")

    let sessions = [lease("m", .manual, ends: 3600),
                    lease("a", .agent, ends: 30, title: "Claude Code", progress: 0.5),
                    lease("c", .command, ends: 30, title: "make test"),
                    lease("s", .application, ends: 7200, title: "Schedule", scheduled: true)]
    let window = PlanLimits.window(id: "session", minutes: 300, usedPercent: 42, resetsAt: now.addingTimeInterval(3600), now: now)
    let plan = PlanLimits(agent: .claude, name: "Claude", source: nil, observedAt: now, plan: "Max", credits: nil, windows: [window])
    let missing = PlanLimits(agent: .codex, name: "ChatGPT", source: nil, observedAt: nil, plan: nil, credits: nil, windows: [])
    let busy = WidgetSnapshot.make(sessions: sessions, limits: [plan, missing], now: now)
    precondition(busy.awake, "Any session means awake")
    precondition(busy.timer?.endsAt == now.addingTimeInterval(3600) && busy.timer?.indefinite == false, "Your own timer's end")
    precondition(busy.tasks.map(\.title) == ["Claude Code", "make test", "Schedule"], "Tasks are everything but your own timer")
    precondition(busy.tasks.first?.kind == .agent && busy.tasks.last?.kind == .scheduled, "Each task keeps its kind")
    precondition(busy.limits.count == 1 && busy.limits[0].usedPercent == 42 && busy.limits[0].label == "5-hour", "Only plans with data")

    let privateSnapshot = WidgetSnapshot.make(sessions: Array(sessions.dropFirst()), limits: [], now: now, privacy: true)
    precondition(privateSnapshot.tasks.allSatisfy { !["a", "c", "s"].contains($0.id) && $0.title == "Private task" })
    precondition(privateSnapshot.current(at: now).awake && privateSnapshot.timer == nil)
    precondition(!privateSnapshot.current(at: now.addingTimeInterval(7201)).awake)
    precondition(busy.current(at: now.addingTimeInterval(31)).tasks.count == 1)
    precondition(busy.current(at: now.addingTimeInterval(3601)).timer == nil)
    precondition(QuietHours.contains(hour: 23, start: 22, end: 7))
    precondition(QuietHours.contains(hour: 6, start: 22, end: 7))
    precondition(!QuietHours.contains(hour: 7, start: 22, end: 7))
    precondition(!QuietHours.contains(hour: 14, start: 22, end: 7))
    let forever = WidgetSnapshot.make(sessions: [lease("m", .manual, ends: nil)], limits: [], now: now)
    precondition(forever.timer?.indefinite == true && forever.timer?.endsAt == nil, "∞ has no end")

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("barista-widget-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = WidgetStore(folder: folder)
    precondition(store.load() == nil, "No file yet")
    let first = try store.save(busy)
    precondition(first, "First save writes")
    let again = try store.save(WidgetSnapshot.make(sessions: sessions, limits: [plan], now: now.addingTimeInterval(5)))
    precondition(!again, "Same content later doesn't rewrite")
    precondition(store.load()?.tasks.count == 3, "Reads back what it wrote")
    let changed = try store.save(resting)
    precondition(changed, "A change writes")
    precondition(store.load()?.awake == false, "Reads the change")
    let old = #"{"awake":true,"generatedAt":"2026-12-12T00:00:00Z","limits":[],"tasks":[]}"#
    precondition((try? CoffeeJSON.decoder().decode(WidgetSnapshot.self, from: Data(old.utf8)))?.today == nil, "Older snapshots still read")
    let withToday = WidgetSnapshot(generatedAt: now, awake: false, timer: nil, tasks: [], limits: [], today: .init(tokens: 5, cost: 1.5, activeSeconds: 60))
    let savedToday = try store.save(withToday)
    precondition(savedToday && store.load()?.today?.cost == 1.5, "Today's stats round-trip and count as a change")
    let fraction = WidgetSnapshot(generatedAt: now, awake: true, timer: .init(endsAt: now.addingTimeInterval(60.4), indefinite: false), tasks: [], limits: [])
    let wroteFraction = try store.save(fraction), rewroteFraction = try store.save(fraction)
    precondition(wroteFraction && !rewroteFraction, "Fractional seconds don't cause a rewrite")
    print("Passed the widget snapshot check: timer, tasks, limits, and writing only on change.")
}
