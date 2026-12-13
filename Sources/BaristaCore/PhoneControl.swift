import BaristaShared
import Foundation

/// Phone views contain no working directories, process IDs, prompts, command lines or local lease IDs.
@MainActor
public struct PhoneControl {
    let session: AwakeSession
    let peer: PairedDevice

    public init(session: AwakeSession, peer: PairedDevice) {
        self.session = session; self.peer = peer
    }

    private func revision(_ state: SessionSnapshot) -> String {
        let leases = state.sessions.map { lease in
            lease.source == .manual ? "\(lease.id):\(lease.expiresAt?.timeIntervalSince1970 ?? 0)" : lease.id
        }
        return peer.opaqueID(([state.stopToken ?? ""] + leases.sorted()).joined(separator: "/"))
    }

    public func state(usage report: UsageReport?, now: Date = Date()) -> PhoneState {
        let state = session.snapshot()
        let shared = peer.shareUsage ? report : nil
        let widget = WidgetSnapshot.make(sessions: state.sessions, limits: shared?.limits ?? [],
                                          today: shared?.periods.first { $0.period == .today }, now: now)
        let tasks = widget.tasks.map { task in
            WidgetSnapshot.Task(id: peer.opaqueID(task.id), title: task.kind.rawValue.capitalized,
                                kind: task.kind, endsAt: task.endsAt, progress: task.progress)
        }
        let snapshot = WidgetSnapshot(generatedAt: now, awake: state.awake, timer: widget.timer,
                                      tasks: tasks, limits: widget.limits, today: widget.today)
        let history = state.history.prefix(10).map { PhoneState.Completion(reason: $0.reason.label, ended: $0.endedAt) }
        let usage = (shared?.periods ?? []).filter { $0.period != .all }.flatMap { period in
            period.agents.map { PhoneState.Usage(period: period.period.label, agent: $0.agent.displayName,
                                                tokens: $0.totals.totalTokens, cost: $0.totals.estimatedCost) }
        }
        return PhoneState(name: peer.name, platform: "mac", revision: revision(state), snapshot: snapshot,
                          control: peer.control, battery: state.battery?.percent, history: history, usage: usage)
    }

    public func apply(_ command: PhoneCommand, revision expected: String) throws {
        if command == .status { return }
        let current = session.snapshot()
        guard peer.control, expected == revision(current) else { throw PhoneError.denied }
        switch command {
        case .status: break
        case .start(let minutes):
            guard session.manualSession == nil, [0, 15, 60, 240].contains(minutes) else { throw PhoneError.denied }
            _ = try session.acquire(title: "Phone timer", source: .manual,
                                    duration: minutes == 0 ? nil : Double(minutes * 60), display: session.keepDisplayAwake)
        case .extend(let minutes):
            guard [15, 30, 60].contains(minutes), let id = session.manualSession?.id else { throw PhoneError.denied }
            try session.extend(id: id, seconds: Double(minutes * 60))
        case .stopTimer:
            guard session.manualSession != nil else { throw PhoneError.denied }
            session.stopManual()
        case .stopTask(let id):
            guard let task = current.sessions.first(where: { $0.source != .manual && peer.opaqueID($0.id) == id }) else {
                throw PhoneError.denied
            }
            session.cancel(id: task.id)
        case .stopAll: session.stop()
        }
    }
}
