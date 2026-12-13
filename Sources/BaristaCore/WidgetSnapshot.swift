import BaristaShared
import Foundation

extension WidgetSnapshot {
    public static func make(sessions: [CoffeeLease], limits: [PlanLimits], today: PeriodUsage? = nil, now: Date) -> WidgetSnapshot {
        let manual = sessions.first { $0.source == .manual }
        let tasks = sessions.filter { $0.source != .manual }.map { lease in
            Task(id: lease.id, title: lease.title,
                 kind: lease.isScheduled ? .scheduled : lease.source == .agent ? .agent : lease.source == .command ? .command : .app,
                 endsAt: lease.expiresAt, progress: lease.progress)
        }
        let limitRows = limits.filter(\.available).flatMap { plan in
            plan.windows.prefix(2).map { window in
                Limit(agent: plan.agent.rawValue, name: plan.name, label: window.label, usedPercent: window.usedPercent,
                      resetsAt: window.resetsAt, pace: window.pace)
            }
        }
        return WidgetSnapshot(generatedAt: now, awake: !sessions.isEmpty,
                              timer: manual.map { Timer(endsAt: $0.expiresAt, indefinite: $0.expiresAt == nil) },
                              tasks: tasks, limits: limitRows,
                              today: today.map { Today(tokens: $0.totalTokens, cost: $0.estimatedCost, activeSeconds: $0.activeSeconds) })
    }
}
