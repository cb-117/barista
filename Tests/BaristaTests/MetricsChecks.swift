import BaristaCore
import Foundation

/// System metrics read sane values from this Mac.
func metricsChecks() {
    let monitor = SystemMonitor()
    let first = monitor.sample()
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
