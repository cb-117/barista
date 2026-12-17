import BaristaShared
import Foundation
import Observation
import WatchConnectivity
#if os(iOS)
import ActivityKit
import LocalAuthentication
import UserNotifications
import UIKit
#endif
import WidgetKit

struct Computer: Identifiable {
    let id: String
    let name: String
    var state: PhoneState?
    var snapshot: WidgetSnapshot? {
        guard let snapshot = state?.snapshot, abs(snapshot.generatedAt.timeIntervalSinceNow) < 120,
              snapshot.timer?.endsAt.map({ $0 > Date() }) ?? true else { return nil }
        return snapshot
    }
    var online: Bool { snapshot != nil }
    var symbol: String {
        switch state?.platform {
        case "windows": "pc"
        case "linux": "server.rack"
        default: "laptopcomputer"
        }
    }
}

/// Only status flows to the watch. No relay capability, shared key or command authority.
@MainActor private final class WatchBridge: NSObject, WCSessionDelegate {
    @MainActor var receive: ((Data?) -> Void)?
    @MainActor var active: (() -> Void)?

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        let data = session.receivedApplicationContext["status"] as? Data
        Task { @MainActor in self.active?(); self.receive?(data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let data = applicationContext["status"] as? Data
        Task { @MainActor in self.receive?(data) }
    }

    #if os(iOS)
    var request: ((Date) -> Void)?
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let date = message["requestTimer"] as? Date else { return }
        Task { @MainActor in self.request?(date) }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func update(_ snapshot: WidgetSnapshot?) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else { return }
        let data = snapshot.flatMap { try? CoffeeJSON.encoder().encode($0) } ?? Data()
        try? WCSession.default.updateApplicationContext(["status": data])
    }
    #endif
}

@MainActor @Observable
final class CompanionStore {
    var computers: [Computer] = []
    var selectedID: Computer.ID?
    var error: String?
    var busy = false
    private let watch = WatchBridge()
    var selected: Computer? { computers.first { $0.id == selectedID } ?? computers.first }

    #if os(iOS)
    var watchDate: Date?
    var token: String?
    var fingerprint: String?
    var wakeID = UserDefaults.standard.string(forKey: "wakeID")
    private var pendingClear = Set(UserDefaults.standard.stringArray(forKey: "pendingWakeClear") ?? []) {
        didSet { UserDefaults.standard.set(Array(pendingClear), forKey: "pendingWakeClear") }
    }

    func optIn(_ active: Bool) async {
        guard loaded, !busy, let id = selected?.id else { return }
        busy = true
        defer { busy = false }
        if active {
            pendingClear.remove(id)
            wakeID = id
            UserDefaults.standard.set(id, forKey: "wakeID")
            UIApplication.shared.registerForRemoteNotifications()
        } else {
            await clearWakeRoute(id)
            publish()
        }
    }

    /// Caller holds the busy flag. Stop local registration first, then use the existing
    /// key and counter to request and verify removal before discarding the pairing.
    private func clearWakeRoute(_ id: String) async {
        if wakeID == id {
            pendingClear.insert(id)
            wakeID = nil
            UserDefaults.standard.removeObject(forKey: "wakeID")
            token = nil
            fingerprint = nil
            UIApplication.shared.unregisterForRemoteNotifications()
        }
        guard pendingClear.contains(id) else { return }
        await exchange(.status, id: id, revision: "")
        if pendingClear.contains(id) {
            error = "Background refresh is off here. The computer didn’t confirm removal. Its route expires within 24 hours of the last registration. Remove this phone on the computer for immediate revocation."
        }
    }

    @discardableResult
    func backgroundRefresh() async -> Bool {
        guard !busy, let id = wakeID, id == selected?.id else { return false }
        busy = true
        defer { busy = false }
        await exchange(.status, id: id, revision: "")
        publish()
        return selected?.online == true
    }

    private var peers: [PairedDevice] = []
    private var loaded = false
    var live = UserDefaults.standard.bool(forKey: "live") {
        didSet {
            UserDefaults.standard.set(live, forKey: "live")
            updateActivity(selected?.snapshot)
        }
    }
    var alerts = UserDefaults.standard.bool(forKey: "alerts")

    init() {
        do {
            peers = try PhoneVault.load()
            computers = peers.map { Computer(id: $0.id, name: $0.name) }
            selectedID = UserDefaults.standard.string(forKey: "selectedComputer")
            loaded = true
        } catch { self.error = "Unlock iPhone and reopen Barista to load your pairings." }
        watch.request = { [weak self] date in
            guard let self, self.selected?.state?.control == true, self.selected?.snapshot?.generatedAt == date else { return }
            self.watchDate = date
        }
        watch.active = { [weak self] in self?.publish() }
        watch.start()
    }

    func pair(_ code: String) async -> Bool {
        guard !busy, loaded else { return false }
        busy = true
        defer { busy = false }
        do {
            var peer = try PairedDevice.scan(code)
            guard peers.count < 8, !peers.contains(where: { $0.id == peer.id }) else { throw PhoneError.denied }
            let request = try peer.request(.status)
            let state = try await PhoneTransport.exchange(request, peer: peer)
            peer.counter = request.request.counter
            peer.name = state.name
            try PhoneVault.save(peers + [peer])
            peers.append(peer)
            computers.append(Computer(id: peer.id, name: peer.name, state: state))
            error = nil
            await changeSelection(peer.id)
            return true
        } catch {
            self.error = "Couldn’t verify pairing. Check the relay and both clocks. Remove any incomplete pairing on the computer and generate a new code."
            return false
        }
    }

    func select(_ id: String) async {
        guard !busy, loaded else { return }
        busy = true
        defer { busy = false }
        await changeSelection(id)
    }

    private func changeSelection(_ id: String) async {
        if let previous = wakeID, previous != id { await clearWakeRoute(previous) }
        watchDate = nil
        selectedID = id
        UserDefaults.standard.set(id, forKey: "selectedComputer")
        publish()
    }

    func remove(_ id: String) async {
        guard !busy, loaded else { return }
        busy = true
        defer { busy = false }
        error = nil
        await clearWakeRoute(id)
        do {
            let remaining = peers.filter { $0.id != id }
            try PhoneVault.save(remaining)
            pendingClear.remove(id)
            peers = remaining
            computers.removeAll { $0.id == id }
            if selectedID == id {
                watchDate = nil
                selectedID = computers.first?.id
                UserDefaults.standard.set(selectedID, forKey: "selectedComputer")
            }
            publish()
        } catch { self.error = "Couldn’t remove pairing. Unlock iPhone and try again." }
    }

    func refresh() async {
        guard !busy, loaded else { return }
        busy = true
        defer { busy = false }
        let ids = computers.map(\.id)
        for id in ids where !Task.isCancelled {
            await exchange(.status, id: id, revision: "")
        }
        publish()
    }

    func send(_ command: PhoneCommand) async {
        guard !busy, let computer = selected, computer.online, let state = computer.state, state.control else { return }
        busy = true
        defer { busy = false }
        do {
            let context = LAContext()
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication,
                localizedReason: "Change awake sessions on \(computer.name)"), selected?.id == computer.id else { return }
            await exchange(command, id: computer.id, revision: state.revision)
            publish()
        } catch { self.error = "Authentication cancelled. No command sent." }
    }

    private func exchange(_ command: PhoneCommand, id: String, revision: String) async {
        guard let index = computers.firstIndex(where: { $0.id == id }),
              let key = peers.firstIndex(where: { $0.id == id }) else { return }
        do {
            let clearing = pendingClear.contains(id)
            let route = clearing ? "" : (wakeID == id ? token : nil)
            let request = try peers[key].request(command, revision: revision, wakeToken: route)
            peers[key].counter = request.request.counter
            try PhoneVault.save(peers)
            let state = try await PhoneTransport.exchange(request, peer: peers[key])
            if clearing && state.wakeRegistered == false { pendingClear.remove(id) }
            if !clearing, selected?.id == id, let old = computers[index].state, alerts { notifyChanges(old, state) }
            computers[index].state = state
            if state.rejected { error = "The computer rejected the change. Check permissions and the latest sessions." }
        } catch {
            if command != .status { self.error = "No confirmation. Check computer status before trying again." }
            if !Task.isCancelled {
                if !pendingClear.contains(id), alerts, selected?.id == id, computers[index].snapshot?.tasks.isEmpty == false {
                    notify("Computer went offline during work")
                }
                computers[index].state = nil
            }
        }
    }

    func setAlerts(_ enabled: Bool) async {
        let center = UNUserNotificationCenter.current()
        if enabled {
            alerts = (try? await center.requestAuthorization(options: [.alert, .sound])) == true
            if !alerts { error = "Enable notifications for Barista in Settings." }
        } else { alerts = false }
        UserDefaults.standard.set(alerts, forKey: "alerts")
        publish()
    }

    private func notifyChanges(_ old: PhoneState, _ new: PhoneState) {
        if let latest = new.history.first, old.history.first?.ended != latest.ended {
            notify("Awake session ended · " + latest.reason)
        }
        for limit in new.snapshot.limits {
            guard let previous = old.snapshot.limits.first(where: { $0.id == limit.id }) else { continue }
            if let level = [100, 95, 80].first(where: { previous.usedPercent < Double($0) && limit.usedPercent >= Double($0) }) {
                notify("A plan window reached \(level)%")
            }
        }
    }

    private func notify(_ text: String, delay: TimeInterval = 1, id: String = UUID().uuidString) {
        let content = UNMutableNotificationContent()
        content.title = "Barista"
        content.body = text
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
        UNUserNotificationCenter.current().add(.init(identifier: id, content: content, trigger: trigger)) { _ in }
    }

    private func updateActivity(_ snapshot: WidgetSnapshot?) {
        let enabled = live
        Task {
            do { try await Self.syncActivity(snapshot, live: enabled) }
            catch { self.error = "Couldn’t start Live Activity. Check Live Activities in Settings." }
        }
    }

    private nonisolated static func syncActivity(_ snapshot: WidgetSnapshot?, live: Bool) async throws {
        let existing = Activity<TimerActivity>.activities
        guard live, let snapshot, snapshot.awake, ActivityAuthorizationInfo().areActivitiesEnabled else {
            for item in existing { await item.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let end = snapshot.timer?.endsAt
        let stale = snapshot.generatedAt.addingTimeInterval(120)
        let state = TimerActivity.ContentState(tasks: snapshot.tasks.count, endsAt: end)
        let content = ActivityContent(state: state, staleDate: min(stale, end ?? stale))
        if let item = existing.first {
            await item.update(content)
        } else {
            _ = try Activity.request(attributes: TimerActivity(), content: content, pushType: nil)
        }
    }

    private func publish() {
        let snapshot = selected?.snapshot
        watch.update(snapshot)
        updateActivity(snapshot)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["timer"])
        if alerts, let end = snapshot?.timer?.endsAt, end.timeIntervalSinceNow > 60 {
            notify("Your timer was due to end in one minute. Open Barista to check or extend it.",
                   delay: end.timeIntervalSinceNow - 60, id: "timer")
        }
        guard let store = WidgetStore.shared(appGroup: Bundle.main.object(forInfoDictionaryKey: "BaristaAppGroup") as? String) else { return }
        let url = store.folder.appendingPathComponent(WidgetSnapshot.fileName)
        if let snapshot {
            // WidgetStore deduplicates payloads. Mobile widgets also need fresh timestamps.
            try? CoffeeJSON.encoder().encode(snapshot).write(to: url, options: [.atomic, .completeFileProtection])
        } else { try? FileManager.default.removeItem(at: url) }
        WidgetCenter.shared.reloadAllTimelines()
    }
    #else
    func requestTimer() {
        guard WCSession.default.isReachable, let date = selected?.snapshot?.generatedAt else {
            error = "Open Barista on your iPhone."
            return
        }
        error = "Confirm in Barista on iPhone."
        WCSession.default.sendMessage(["requestTimer": date], replyHandler: nil) { _ in
            Task { @MainActor in self.error = "Open Barista on iPhone and try again." }
        }
    }

    init() {
        watch.receive = { [weak self] data in
            guard let self else { return }
            let group = Bundle.main.object(forInfoDictionaryKey: "BaristaAppGroup") as? String
            if let store = WidgetStore.shared(appGroup: group) {
                let file = store.folder.appendingPathComponent(WidgetSnapshot.fileName)
                if let data, !data.isEmpty { try? data.write(to: file, options: [.atomic, .completeFileProtection]) }
                else { try? FileManager.default.removeItem(at: file) }
                WidgetCenter.shared.reloadAllTimelines()
            }
            guard let data, let snapshot = try? CoffeeJSON.decoder().decode(WidgetSnapshot.self, from: data) else {
                self.computers = []
                return
            }
            let state = PhoneState(name: "Paired computer", platform: "", revision: "", snapshot: snapshot,
                                   control: false, battery: nil, history: [], usage: [])
            self.computers = [Computer(id: "watch", name: state.name, state: state)]
        }
        watch.start()
    }
    #endif
}
