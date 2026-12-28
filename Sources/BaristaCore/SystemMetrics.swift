import Darwin
import Foundation
import IOKit
import IOKit.ps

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
    /// GPU busy percent from the graphics driver; nil where it doesn't report one.
    public var gpuPercent: Double?
    /// Bytes per second in and out across network interfaces since the previous sample.
    public var networkIn: Double?
    public var networkOut: Double?
    public var batteryCycles: Int?
    /// "Good", "Fair", "Poor", or "Check Battery", as macOS reports it.
    public var batteryHealth: String?

    public var memoryPercent: Double { memoryTotal == 0 ? 0 : Double(memoryUsed) / Double(memoryTotal) * 100 }
    public var diskUsedPercent: Double { diskTotal == 0 ? 0 : Double(diskTotal - min(diskFree, diskTotal)) / Double(diskTotal) * 100 }
}

/// Takes samples; keeps the previous CPU tick counts so each sample reports usage since the last one.
public final class SystemMonitor: @unchecked Sendable {
    private var previousTicks: [UInt32]?
    private var previousNetwork: (bytesIn: UInt64, bytesOut: UInt64, at: Date)?
    private let lock = NSLock()
    public init() {}

    public func sample() -> SystemMetrics {
        lock.lock(); defer { lock.unlock() }
        var cpu: Double?
        if let ticks = Self.cpuTicks() {
            if let previous = previousTicks { cpu = Self.cpuPercent(from: previous, to: ticks) }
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
        metrics.gpuPercent = Self.gpu()
        let network = Self.networkBytes(), now = Date()
        if let previous = previousNetwork, now > previous.at, network.bytesIn >= previous.bytesIn, network.bytesOut >= previous.bytesOut {
            let seconds = now.timeIntervalSince(previous.at)
            metrics.networkIn = Double(network.bytesIn - previous.bytesIn) / seconds
            metrics.networkOut = Double(network.bytesOut - previous.bytesOut) / seconds
        }
        previousNetwork = (network.bytesIn, network.bytesOut, now)
        let battery = Self.batteryDetails()
        metrics.batteryCycles = battery.cycles
        metrics.batteryHealth = battery.health
        var level: Int32 = 1
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            metrics.memoryPressure = level >= 4 ? "critical" : level >= 2 ? "warning" : "normal"
        }
        return metrics
    }

    /// Busy and total ticks summed over every core.
    /// Busy time between two readings. Each counter is 32-bit and wraps, so subtract them one by one.
    static func cpuPercent(from old: [UInt32], to new: [UInt32]) -> Double? {
        guard old.count == new.count else { return nil }
        var busy: UInt64 = 0, total: UInt64 = 0
        for i in new.indices {
            let ticks = UInt64(new[i] &- old[i])
            total += ticks
            if i % Int(CPU_STATE_MAX) != Int(CPU_STATE_IDLE) { busy += ticks }
        }
        return total > 0 ? Double(busy) / Double(total) * 100 : nil
    }

    /// Every core's counters, CPU_STATE_MAX per core.
    static func cpuTicks() -> [UInt32]? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)) }
        return (0..<Int(infoCount)).map { UInt32(bitPattern: info[$0]) }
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

    /// "Device Utilization %" from the first graphics accelerator that reports it.
    static func gpu() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any], let busy = stats["Device Utilization %"] as? NSNumber {
                return busy.doubleValue
            }
        }
        return nil
    }

    /// Total bytes received and sent on every interface except loopback.
    static func networkBytes() -> (bytesIn: UInt64, bytesOut: UInt64) {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return (0, 0) }
        defer { freeifaddrs(first) }
        var bytesIn: UInt64 = 0, bytesOut: UInt64 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            let flags = Int32(entry.pointee.ifa_flags)
            if let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
               flags & IFF_LOOPBACK == 0, let raw = entry.pointee.ifa_data {
                let data = raw.assumingMemoryBound(to: if_data.self).pointee
                bytesIn += UInt64(data.ifi_ibytes)
                bytesOut += UInt64(data.ifi_obytes)
            }
            cursor = entry.pointee.ifa_next
        }
        return (bytesIn, bytesOut)
    }

    /// Cycle count from the battery controller and health from the power-source info.
    static func batteryDetails() -> (cycles: Int?, health: String?) {
        var cycles: Int?
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            cycles = (IORegistryEntryCreateCFProperty(service, "CycleCount" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue
            IOObjectRelease(service)
        }
        var health: String?
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                if let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                   let value = details[kIOPSBatteryHealthKey] as? String { health = value }
            }
        }
        return (cycles, health)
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
