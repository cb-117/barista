@testable import BaristaCore
import Foundation

/// System metrics read sane values from this Mac.
func metricsChecks() {
    let monitor = SystemMonitor()
    let first = monitor.sample()
    // user, system, idle, nice for one core; the idle counter wraps past 32 bits.
    precondition(SystemMonitor.cpuPercent(from: [10, 0, UInt32.max - 9, 0], to: [40, 0, 60, 0]) == 30, "Wrapped counters still give a percentage")
    precondition(first.cpuPercent == nil, "The first sample has no CPU baseline")
    var spin = 0.0
    for index in 0..<2_000_000 { spin += sqrt(Double(index)) }
    let second = monitor.sample()
    precondition(spin > 0)
    precondition((second.cpuPercent ?? -1) >= 0 && (second.cpuPercent ?? 101) <= 100, "CPU is a percentage: \(String(describing: second.cpuPercent))")
    precondition(second.memoryTotal > 1 << 30 && second.memoryUsed > 0 && second.memoryUsed <= second.memoryTotal, "Memory")
    precondition(second.diskTotal > 0 && second.diskFree <= second.diskTotal, "Startup disk")
    precondition(second.uptime > 0, "Uptime")
    print("Passed the metrics check: CPU, memory, startup disk, and uptime.")
}
