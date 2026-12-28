import BaristaCore
import Foundation

extension MCPServer {
    private func metrics() -> SystemMetrics {
        _ = monitor.sample()
        Thread.sleep(forTimeInterval: 0.1)
        return monitor.sample()
    }

    private func health(_ m: SystemMetrics) -> MCPObject {
        ["cores": m.cores, "cpuPercent": m.cpuPercent.map { $0 as Any } ?? NSNull(), "loadAverage": m.load,
         "memory": ["usedBytes": m.memoryUsed, "totalBytes": m.memoryTotal, "percent": m.memoryPercent,
                    "pressure": m.memoryPressure, "swapUsedBytes": m.swapUsed] as MCPObject,
         "startupDisk": ["freeBytes": m.diskFree, "totalBytes": m.diskTotal, "usedPercent": m.diskUsedPercent] as MCPObject,
         "power": ["batteryPercent": m.battery.map { $0.percent as Any } ?? NSNull(),
                   "onBattery": m.battery?.onBattery ?? false, "lowPowerMode": m.lowPowerMode] as MCPObject,
         "thermal": m.thermal, "uptimeSeconds": Int(m.uptime)]
    }

    private func prompts(_ args: MCPObject) -> MCPObject {
        let search = (args["search"] as? String)?.lowercased() ?? ""
        let agent = args["agent"] as? String
        let offset = Int(args["cursor"] as? String ?? "0") ?? 0
        let count = args["limit"] as? Int ?? 30
        let rows = PromptLog.recent(days: args["days"] as? Int ?? 7, limit: min(5000, offset + count + 1),
                                    agent: agent, search: search).map {
            ["agent": $0.agent, "date": $0.date.ISO8601Format(),
             "project": $0.project.map { ($0 as NSString).lastPathComponent as Any } ?? NSNull(),
             "text": String($0.text.unicodeScalars.prefix(2000))] as MCPObject
        }
        return ["prompts": rows]
    }

    func insights(_ name: String, _ args: MCPObject, _ state: SessionSnapshot) throws -> MCPObject {
        switch name {
        case "barista_prompts": return prompts(args)
        case "barista_system": return health(metrics())
        case "barista_capacity":
            let c = Advisor.capacity(metrics())
            return ["agents": c.agents, "limits": c.limits, "unknowns": c.unknowns]
        default: break
        }
        if let old = snapshot, !(0..<60).contains(Date().timeIntervalSince(old.generatedAt)) { snapshot = nil }
        if snapshot == nil { snapshot = UsageStore.report(periods: UsagePeriod.allCases) }
        let report = snapshot!
        let period = name == "barista_overview" ? "today" : args["period"] as? String ?? "week"
        guard let usage = report.periods.first(where: { $0.period.rawValue == period }) else {
            throw MCPFailure("unavailable", "No usage for the selected period.")
        }
        var result: MCPObject = ["generatedAt": report.generatedAt.ISO8601Format(), "freshForSeconds": 60]
        let plans = report.limits.flatMap { plan in
            plan.windows.filter(\.isPlanWindow).map { Advisor.Plan(agent: plan.agent.rawValue, label: $0.label, usedPercent: $0.usedPercent,
                                            resetsAt: $0.resetsAt, limitAt: $0.limitAt) }
        }
        func totals(_ u: PeriodUsage) -> MCPObject {
            ["id": u.period.rawValue, "activeSeconds": u.activeSeconds, "totalTokens": u.totalTokens, "estimatedCost": u.estimatedCost]
        }
        func limits() -> [MCPObject] {
            report.limits.map { plan in
                ["agent": plan.agent.rawValue, "name": plan.name, "available": plan.available,
                 "plan": plan.plan.map { $0 as Any } ?? NSNull(), "observedAt": plan.observedAt.map { $0.ISO8601Format() as Any } ?? NSNull(),
                 "windows": plan.windows.map { w -> MCPObject in
                    ["label": w.label, "usedPercent": w.usedPercent, "resetsAt": w.resetsAt.map { $0.ISO8601Format() as Any } ?? NSNull(),
                     "projectedPercent": w.projectedPercent.map { $0 as Any } ?? NSNull(), "pace": w.pace.map { $0 as Any } ?? NSNull(),
                     "runsOutAt": w.limitAt.map { $0.ISO8601Format() as Any } ?? NSNull()]
                 }] as MCPObject
            }
        }
        switch name {
        case "barista_preflight", "barista_recommendations":
            let age = report.limits.compactMap(\.observedAt).min().map { Date().timeIntervalSince($0) }
            let advice = Advisor.preflight(requestedAgents: args["agents"] as? Int ?? 1, minutes: args["minutes"] as? Double ?? 60,
                                           metrics: metrics(), plans: plans, metricsAge: 0, plansAge: age)
            result["decision"] = advice.decision
            result["recommendedAgents"] = advice.recommendedAgents
            result["reasons"] = advice.reasons
            result["recommendations"] = advice.recommendations
            result["unknowns"] = advice.unknowns
            result["confidence"] = advice.confidence
        case "barista_overview":
            result["awake"] = state.awake
            result["sessionCount"] = state.sessions.count
            result["today"] = totals(usage)
            result["plans"] = limits()
        case "barista_limits": result["plans"] = limits()
        case "barista_forecast":
            result["forecast"] = plans.map { ["agent": $0.agent, "label": $0.label, "forecast": Advisor.forecast($0)] }
        case "barista_compare":
            result["period"] = totals(usage)
            result["baseline"] = report.periods.first { $0.period.rawValue == args["baseline"] as? String ?? "month" }.map(totals)
        case "barista_usage":
            let one = report.jsonObject
            var row = (one["periods"] as! [MCPObject]).first { $0["id"] as? String == period }!
            row.removeValue(forKey: "projects")
            result["periods"] = [row]
            result["limits"] = one["limits"]
            result["estimateNote"] = UsageReport.estimateNote
        case "barista_spend", "barista_agents":
            result["period"] = period
            result["agents"] = usage.agents.map { ["agent": $0.agent.rawValue, "sessions": $0.totals.sessions,
                                                   "tokens": $0.totals.totalTokens, "estimatedCost": $0.totals.estimatedCost.map { $0 as Any } ?? NSNull()] as MCPObject }
            if name == "barista_agents" {
                result["agents"] = HookAgent.supported.map { client -> MCPObject in
                    let stats = usage.agents.first { $0.agent.rawValue == client.rawValue }
                    return ["agent": client.rawValue, "name": client.displayName,
                            "sessions": stats.map { $0.totals.sessions as Any } ?? NSNull(),
                            "tokens": stats.map { $0.totals.totalTokens as Any } ?? NSNull(),
                            "estimatedCost": stats?.totals.estimatedCost.map { $0 as Any } ?? NSNull()]
                }
                break
            }
            result["totalTokens"] = usage.totalTokens
            result["estimatedCost"] = usage.estimatedCost
            result["note"] = UsageReport.estimateNote
            result["tokensByType"] = ["input": usage.agents.reduce(0) { $0 + $1.totals.inputTokens },
                                      "output": usage.agents.reduce(0) { $0 + $1.totals.outputTokens },
                                      "cacheRead": usage.agents.reduce(0) { $0 + $1.totals.cacheReadTokens },
                                      "cacheWrite": usage.agents.reduce(0) { $0 + $1.totals.cacheWriteTokens }]
            let models = usage.agents.flatMap { a in a.models.map { (a.agent.rawValue, $0) } }
                .sorted { ($0.1.estimatedCost ?? 0) > ($1.1.estimatedCost ?? 0) }
            result["models"] = models.prefix(20).map { ["agent": $0.0, "model": $0.1.model, "tokens": $0.1.totalTokens,
                                                        "estimatedCost": $0.1.estimatedCost.map { $0 as Any } ?? NSNull()] as MCPObject }
        case "barista_projects":
            result["period"] = period
            result["projects"] = usage.projects.map {
                ["name": $0.name, "activeMinutes": $0.totals.activeSeconds / 60, "sessions": $0.totals.sessions,
                 "tokens": $0.totals.totalTokens, "estimatedCost": $0.totals.estimatedCost.map { $0 as Any } ?? NSNull(),
                 "agents": $0.agents.map(\.agent.rawValue)] as MCPObject
            }
        case "barista_days", "barista_anomalies":
            var days: [String: (Int, Int, Double)] = [:]
            let calendar = Calendar.current
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = "yyyy-MM-dd"
            let totals = report.index?.select(UsageQuery(range: .all), now: report.generatedAt, calendar: calendar)
            for (day, summary) in totals?.days ?? [:] {
                days[formatter.string(from: day)] = (summary.seconds, summary.tokens, summary.cost ?? 0)
            }
            let dates = days.keys.sorted(by: >)
            if name == "barista_anomalies" {
                result["spikes"] = Advisor.spikes(dates.map { ($0, Double(days[$0]!.1)) }).map {
                    ["date": $0.date, "tokens": $0.value, "times": $0.times] as MCPObject
                }
            } else {
                result["days"] = dates.prefix(args["days"] as? Int ?? 14).map { key -> MCPObject in
                    let value = days[key]!
                    return ["date": key, "activeMinutes": value.0 / 60, "tokens": value.1, "estimatedCost": value.2]
                }
            }
        default: throw MCPFailure("unavailable", "Tool not supported.")
        }
        return result
    }
}
