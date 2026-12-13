import BaristaShared
import Foundation

extension WidgetSnapshot {
    public static func make(sessions: [CoffeeLease], limits: [PlanLimits], today: PeriodUsage? = nil, now: Date,
                            privacy: Bool = false, periods: [PeriodUsage] = []) -> WidgetSnapshot {
        let manual = sessions.first { $0.source == .manual }
        let tasks = sessions.filter { $0.source != .manual }.enumerated().map { index, lease in
            Task(id: privacy ? "task-\(index)" : lease.id, title: privacy ? "Private task" : lease.title,
                 kind: lease.isScheduled ? .scheduled : lease.source == .agent ? .agent : lease.source == .command ? .command : .app,
                 endsAt: lease.expiresAt, progress: lease.progress)
        }
        let limitRows = limits.filter(\.available).flatMap { plan in
            plan.windows.prefix(2).map { window in
                Limit(agent: plan.agent.rawValue, name: plan.name, label: window.label, usedPercent: window.usedPercent,
                      resetsAt: window.resetsAt, pace: window.pace)
            }
        }
        var result = WidgetSnapshot(generatedAt: now, awake: !sessions.isEmpty,
                              timer: manual.map { Timer(endsAt: $0.expiresAt, indefinite: $0.expiresAt == nil) },
                              tasks: tasks, limits: privacy ? [] : limitRows,
                              today: privacy ? nil : today.map { Today(tokens: $0.totalTokens, cost: $0.estimatedCost, activeSeconds: $0.activeSeconds) })
        result.privacy = privacy ? true : nil
        if !privacy && !periods.isEmpty {
            result.summaries = periods.flatMap { item -> [Summary] in
                let component: Calendar.Component
                switch item.period {
                case .today: component = .day
                case .week: component = .weekOfYear
                case .month: component = .month
                case .all: return []
                }
                var calendar = Calendar.current
                calendar.firstWeekday = 2
                guard let end = calendar.dateInterval(of: component, for: now)?.end else { return [] }
                let all = Summary(period: item.period.rawValue, agent: "all", tokens: item.totalTokens,
                                  cost: item.agents.contains { $0.totals.estimatedCost != nil } ? item.estimatedCost : nil,
                                  activeSeconds: item.activeSeconds, expiresAt: end)
                return [all] + item.agents.map { agent in
                    Summary(period: item.period.rawValue, agent: agent.agent.rawValue,
                            tokens: agent.agent == .cursor ? nil : agent.totals.totalTokens,
                            cost: agent.totals.estimatedCost, activeSeconds: agent.totals.activeSeconds, expiresAt: end)
                }
            }
        }
        return result
    }
}
