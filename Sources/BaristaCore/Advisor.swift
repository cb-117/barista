import Foundation

/// Resource-aware advice for agents: can this Mac and these plans take a workload, how many agents to
/// run, when limits run out, and what looks unusual. Pure functions over measured inputs, so every
/// recommendation says what it was based on, how fresh that was, and what was unknown.
public enum Advisor {
    public struct Plan: Sendable, Equatable {
        public let agent: String
        public let label: String
        public let usedPercent: Double
        public let resetsAt: Date?
        public let limitAt: Date?
        public init(agent: String, label: String, usedPercent: Double, resetsAt: Date?, limitAt: Date?) {
            self.agent = agent; self.label = label; self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.limitAt = limitAt
        }
    }

    public struct Preflight: Sendable, Equatable {
        /// proceed, reduce_concurrency, or defer.
        public let decision: String
        public let recommendedAgents: Int
        public let reasons: [String]
        public let recommendations: [String]
        /// high, medium, or low: lower when telemetry is missing or stale.
        public let confidence: String
        public let unknowns: [String]
    }

    /// Memory one coding agent tends to use with its tools and a build running, as a planning figure.
    public static let memoryPerAgent: UInt64 = 1_500_000_000

    /// How many agents this Mac can run now: bounded by free memory, cores, heat, and battery.
    public static func capacity(_ metrics: SystemMetrics?) -> (agents: Int, limits: [String], unknowns: [String]) {
        guard let m = metrics else { return (2, [], ["system metrics"]) }
        var limits: [String] = []
        let free = m.memoryTotal > m.memoryUsed ? m.memoryTotal - m.memoryUsed : 0
        var byMemory = Int(free / memoryPerAgent)
        if m.memoryPressure == "warning" { byMemory /= 2; limits.append("memory pressure is elevated") }
        if m.memoryPressure == "critical" { byMemory = 0; limits.append("memory pressure is critical") }
        var byCPU = max(1, m.cores / 2)
        if let load = m.load.first, load > Double(m.cores) {
            byCPU = max(1, byCPU / 2); limits.append("CPU load \(String(format: "%.1f", load)) is above \(m.cores) cores")
        }
        var agents = min(byMemory, byCPU, 12)
        if m.thermal == "serious" { agents = min(agents, 2); limits.append("the Mac is running hot") }
        if m.thermal == "critical" { agents = 0; limits.append("the Mac is critically hot") }
        if m.battery?.onBattery == true {
            agents = min(agents, max(1, agents / 2)); limits.append("on battery")
            if (m.battery?.percent ?? 100) <= 20 { agents = min(agents, 1); limits.append("battery at \(m.battery?.percent ?? 0)%") }
        }
        if m.lowPowerMode { agents = min(agents, 2); limits.append("Low Power Mode is on") }
        return (max(0, agents), limits, m.cpuPercent == nil ? ["CPU usage (one sample only)"] : [])
    }

    /// Whether to start `requestedAgents` agents for about `minutes`, given this Mac and the plans.
    public static func preflight(requestedAgents: Int, minutes: Double, metrics: SystemMetrics?, plans: [Plan],
                                 metricsAge: TimeInterval, plansAge: TimeInterval?, now: Date = Date()) -> Preflight {
        let capacity = capacity(metrics)
        var reasons = capacity.limits
        var recommendations: [String] = []
        var unknowns = capacity.unknowns
        var recommended = min(max(1, requestedAgents), max(capacity.agents, 0))
        let end = now.addingTimeInterval(minutes * 60)

        // A plan that runs out before the work ends, or before its reset, limits the run.
        if plans.isEmpty { unknowns.append("plan limits") }
        for plan in plans {
            let remaining = max(0, 100 - plan.usedPercent)
            if remaining < 5 {
                reasons.append("\(plan.agent) \(plan.label) is \(Int(plan.usedPercent))% used")
                if let reset = plan.resetsAt { recommendations.append("Wait for \(plan.agent) \(plan.label) to reset at \(iso(reset)), or use another agent") }
            } else if let runsOut = plan.limitAt, runsOut < end {
                recommended = max(1, recommended / 2)
                reasons.append("\(plan.agent) \(plan.label) is on pace to run out at \(iso(runsOut)), before this work ends")
                recommendations.append("Use fewer agents or a cheaper model on \(plan.agent)")
            } else if remaining < 20 {
                recommended = max(1, min(recommended, 2))
                reasons.append("\(plan.agent) \(plan.label) has \(Int(remaining))% left")
            }
        }

        // One used-up window stops its agent, whatever its other windows have left.
        let blocked = Set(plans.filter { 100 - $0.usedPercent < 5 }.map(\.agent))
        let decision: String
        if capacity.agents == 0 || !plans.isEmpty && plans.allSatisfy({ blocked.contains($0.agent) }) {
            decision = "defer"
            recommended = 0
            recommendations.append("Reassess in 15 minutes")
        } else if recommended < requestedAgents {
            decision = "reduce_concurrency"
            recommendations.insert("Run \(recommended) concurrent agent\(recommended == 1 ? "" : "s")", at: 0)
            recommendations.append("Reassess capacity in 15 minutes")
        } else {
            decision = "proceed"
            recommendations.insert("Run \(requestedAgents) agent\(requestedAgents == 1 ? "" : "s")", at: 0)
        }
        if metrics?.memoryPressure == "warning" { recommendations.append("Defer memory-intensive builds") }
        if metricsAge > 60 { unknowns.append("system metrics are \(Int(metricsAge)) seconds old") }
        if let plansAge, plansAge > 900 { unknowns.append("plan limits are \(Int(plansAge / 60)) minutes old") }
        let confidence = unknowns.isEmpty ? "high" : unknowns.count == 1 ? "medium" : "low"
        return Preflight(decision: decision, recommendedAgents: recommended, reasons: reasons,
                         recommendations: recommendations, confidence: confidence, unknowns: unknowns)
    }

    /// Days whose value is well above the rest: more than twice the median and the mean plus two deviations.
    public static func spikes(_ values: [(date: String, value: Double)]) -> [(date: String, value: Double, times: Double)] {
        let active = values.map(\.value).filter { $0 > 0 }
        guard active.count >= 5 else { return [] }
        let mean = active.reduce(0, +) / Double(active.count)
        let deviation = (active.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(active.count)).squareRoot()
        let median = active.sorted()[active.count / 2]
        return values.compactMap { day in
            guard day.value > mean + 2 * deviation, day.value > 2 * median else { return nil }
            return (day.date, day.value, (day.value / max(median, 0.0001) * 10).rounded() / 10)
        }
    }

    /// Plain-language forecast for one limit window.
    public static func forecast(_ plan: Plan, now: Date = Date()) -> String {
        if plan.usedPercent >= 100 { return plan.resetsAt.map { "Used up until \(iso($0))." } ?? "Used up." }
        if let runsOut = plan.limitAt { return "On pace to run out at \(iso(runsOut)), before it resets." }
        if let reset = plan.resetsAt { return "On pace to last until it resets at \(iso(reset))." }
        return "No reset time reported."
    }

    static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
}
