import Darwin
import Foundation

/// A snapshot of how hard this Mac is working: CPU, memory, startup-disk space, battery, heat, and uptime.
/// Read with public system calls; nothing is stored or sent.
public struct SystemMetrics: Sendable, Equatable {
    /// 0–100 across all cores since the previous sample; nil on the first sample.
    public var cpuPercent: Double?
    public var memoryUsed: UInt64
    public var memoryTotal: UInt64
    public var diskFree: UInt64
    public var diskTotal: UInt64
    public var battery: BatteryState?
    /// nominal, fair, serious, or critical.
    public var thermal: String
    public var uptime: TimeInterval
    /// 1-, 5-, and 15-minute load averages, and the number of CPU cores to compare them with.
    public var load: [Double] = []
    public var cores: Int = ProcessInfo.processInfo.activeProcessorCount
    public var swapUsed: UInt64 = 0
    public var lowPowerMode: Bool = false
    /// Memory pressure the way macOS judges it: normal, warning, or critical.
    public var memoryPressure: String = "normal"

    public var memoryPercent: Double { memoryTotal == 0 ? 0 : Double(memoryUsed) / Double(memoryTotal) * 100 }
    public var diskUsedPercent: Double { diskTotal == 0 ? 0 : Double(diskTotal - min(diskFree, diskTotal)) / Double(diskTotal) * 100 }
}

/// Takes samples; keeps the previous CPU tick counts so each sample reports usage since the last one.
public final class SystemMonitor: @unchecked Sendable {
    private var previousTicks: (busy: UInt64, total: UInt64)?
    private let lock = NSLock()
    public init() {}

    public func sample() -> SystemMetrics {
        lock.lock(); defer { lock.unlock() }
        var cpu: Double?
        if let ticks = Self.cpuTicks() {
            if let previous = previousTicks, ticks.total > previous.total {
                cpu = Double(ticks.busy - previous.busy) / Double(ticks.total - previous.total) * 100
            }
            previousTicks = ticks
        }
        let memory = Self.memory()
        let disk = Self.disk()
        var metrics = SystemMetrics(cpuPercent: cpu, memoryUsed: memory.used, memoryTotal: memory.total,
                                    diskFree: disk.free, diskTotal: disk.total, battery: SystemState.battery(),
                                    thermal: Self.thermal(), uptime: ProcessInfo.processInfo.systemUptime)
        var averages = [Double](repeating: 0, count: 3)
        if getloadavg(&averages, 3) == 3 { metrics.load = averages.map { ($0 * 100).rounded() / 100 } }
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { metrics.swapUsed = swap.xsu_used }
        metrics.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        var level: Int32 = 1
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            metrics.memoryPressure = level >= 4 ? "critical" : level >= 2 ? "warning" : "normal"
        }
        return metrics
    }

    /// Busy and total ticks summed over every core.
    static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)) }
        var busy: UInt64 = 0, total: UInt64 = 0
        for core in 0..<Int(count) {
            let base = core * Int(CPU_STATE_MAX)
            let user = UInt64(info[base + Int(CPU_STATE_USER)]), system = UInt64(info[base + Int(CPU_STATE_SYSTEM)])
            let nice = UInt64(info[base + Int(CPU_STATE_NICE)]), idle = UInt64(info[base + Int(CPU_STATE_IDLE)])
            busy += user + system + nice
            total += user + system + nice + idle
        }
        return (busy, total)
    }

    /// Used memory the way Activity Monitor counts it: app (active and wired) plus compressed.
    static func memory() -> (used: UInt64, total: UInt64) {
        let total = ProcessInfo.processInfo.physicalMemory
        var stats = vm_statistics64()
        var size = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &size) }
        }
        guard result == KERN_SUCCESS else { return (0, total) }
        let page = UInt64(getpagesize())
        let used = (UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        return (min(used, total), total)
    }

    /// Free space on the startup disk, counting space macOS can purge for important data.
    static func disk() -> (free: UInt64, total: UInt64) {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        return (UInt64(max(0, values?.volumeAvailableCapacityForImportantUsage ?? 0)), UInt64(max(0, values?.volumeTotalCapacity ?? 0)))
    }

    static func thermal() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "nominal"
        }
    }
}
