@testable import BaristaCore
import Foundation

/// Preflight, capacity, spikes, and forecasts reach the decisions their inputs call for.
func advisorChecks() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func mac(freeGB: Double = 32, pressure: String = "normal", load: Double = 2, thermal: String = "nominal", onBattery: Bool = false, percent: Int = 90) -> SystemMetrics {
        let total: UInt64 = 64 << 30
        return SystemMetrics(cpuPercent: 20, memoryUsed: total - UInt64(freeGB * Double(1 << 30)), memoryTotal: total,
                             diskFree: 100 << 30, diskTotal: 1000 << 30, battery: BatteryState(percent: percent, onBattery: onBattery),
                             thermal: thermal, uptime: 1000, load: [load, load, load], cores: 12, memoryPressure: pressure)
    }
    let plenty = [Advisor.Plan(agent: "claude", label: "Weekly", usedPercent: 30, resetsAt: now.addingTimeInterval(86400), limitAt: nil)]

    var result = Advisor.preflight(requestedAgents: 4, minutes: 30, metrics: mac(), plans: plenty, metricsAge: 3, plansAge: 60, now: now)
    precondition(result.decision == "proceed" && result.recommendedAgents == 4 && result.confidence == "high", "Room for 4: \(result)")

    result = Advisor.preflight(requestedAgents: 8, minutes: 45, metrics: mac(freeGB: 6), plans: plenty, metricsAge: 3, plansAge: 60, now: now)
    precondition(result.decision == "reduce_concurrency" && result.recommendedAgents == 4, "6 GB free fits 4: \(result)")

    result = Advisor.preflight(requestedAgents: 2, minutes: 30, metrics: mac(thermal: "critical"), plans: plenty, metricsAge: 3, plansAge: 60, now: now)
    precondition(result.decision == "defer" && result.recommendedAgents == 0, "Critically hot defers")

    let runningOut = [Advisor.Plan(agent: "claude", label: "5-hour", usedPercent: 80, resetsAt: now.addingTimeInterval(7200), limitAt: now.addingTimeInterval(1200))]
    result = Advisor.preflight(requestedAgents: 4, minutes: 60, metrics: mac(), plans: runningOut, metricsAge: 3, plansAge: 60, now: now)
    precondition(result.decision == "reduce_concurrency" && result.recommendedAgents == 2, "A plan that runs out mid-work halves the run")

    let usedUp = [Advisor.Plan(agent: "claude", label: "Weekly", usedPercent: 99, resetsAt: now.addingTimeInterval(3600), limitAt: nil)]
    result = Advisor.preflight(requestedAgents: 1, minutes: 10, metrics: mac(), plans: usedUp, metricsAge: 3, plansAge: 60, now: now)
    precondition(result.decision == "defer", "Every plan used up defers")

    result = Advisor.preflight(requestedAgents: 1, minutes: 10, metrics: mac(), plans: usedUp + [Advisor.Plan(agent: "claude", label: "5-hour", usedPercent: 5, resetsAt: nil, limitAt: nil)], metricsAge: 3, plansAge: 60, now: now)
    precondition(result.decision == "defer", "A used-up weekly limit blocks an agent whose session limit has room")
    result = Advisor.preflight(requestedAgents: 1, minutes: 10, metrics: mac(), plans: usedUp + [Advisor.Plan(agent: "codex", label: "Weekly", usedPercent: 5, resetsAt: nil, limitAt: nil)], metricsAge: 3, plansAge: 60, now: now)
    precondition(result.decision == "proceed", "Another agent with room can still run")

    result = Advisor.preflight(requestedAgents: 2, minutes: 10, metrics: nil, plans: [], metricsAge: 999, plansAge: nil, now: now)
    precondition(result.confidence == "low" && result.unknowns.contains("plan limits"), "Missing telemetry stays unknown")

    precondition(Advisor.capacity(mac(onBattery: true, percent: 15)).agents == 1, "Low battery allows one agent")
    precondition(Advisor.capacity(mac(pressure: "critical")).agents == 0, "Critical memory pressure allows none")

    let days = (1...10).map { (date: "2026-12-\($0)", value: 10.0) } + [(date: "2026-12-11", value: 90.0)]
    precondition(Advisor.spikes(days).map(\.date) == ["2026-12-11"], "Finds the one spike")
    precondition(Advisor.spikes(Array(days.prefix(3))).isEmpty, "Too little history finds nothing")
    precondition(Advisor.forecast(runningOut[0], now: now).hasPrefix("On pace to run out"), "Forecast names the early run-out")
    print("Passed the advisor check: preflight, capacity, spikes, and forecasts.")
}
