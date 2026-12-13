import AppKit
import BaristaCore
import Charts
import SwiftUI

/// This Mac, live: CPU, GPU, memory, network, storage, battery, and health, with the last few minutes charted.
struct SystemView: View {
    @ObservedObject var runtime: AppRuntime
    @AppStorage("privacyMode") private var privacy = false
    private let accent = CoffeeTheme.accent
    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                LazyVGrid(columns: columns, spacing: 14) {
                    chartCard("CPU", symbol: "cpu", value: runtime.metrics?.cpuPercent.map(percent),
                              detail: runtime.metrics.map { "Load \(String(format: "%.2f", $0.load.first ?? 0)) on \($0.cores) cores" } ?? "",
                              series: { $0.cpuPercent }, max: 100)
                    chartCard("GPU", symbol: "square.stack.3d.up", value: runtime.metrics?.gpuPercent.map(percent),
                              detail: runtime.metrics?.gpuPercent == nil ? "Not reported on this Mac" : "Graphics busy time",
                              series: { $0.gpuPercent }, max: 100)
                    chartCard("Memory", symbol: "memorychip", value: runtime.metrics.map { percent($0.memoryPercent) },
                              detail: runtime.metrics.map { "\(bytes($0.memoryUsed)) of \(bytes($0.memoryTotal)) · pressure \($0.memoryPressure) · swap \(bytes($0.swapUsed))" } ?? "",
                              series: { $0.memoryPercent }, max: 100)
                    networkCard
                }
                if let first = runtime.metricsHistory.first {
                    Text("Samples since \(first.date.formatted(date: .omitted, time: .standard)) while monitoring · up to six minutes")
                        .font(.caption).foregroundStyle(.secondary)
                }
                storageCard
                batteryCard
            }
            .padding(24)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
        }
        .tint(accent)
        .onAppear { runtime.watchMetrics(true) }
        .onDisappear { runtime.watchMetrics(false) }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "laptopcomputer").font(.system(size: 30)).foregroundStyle(accent)
                .frame(width: 58, height: 58)
                .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(privacy ? "This Mac" : (Host.current().localizedName ?? "This Mac")).font(.title2.weight(.semibold))
                Text("macOS \(ProcessInfo.processInfo.operatingSystemVersionString) · \(Self.chip) · \(bytes(ProcessInfo.processInfo.physicalMemory)) memory")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let m = runtime.metrics {
                VStack(alignment: .trailing, spacing: 4) {
                    badge(m.thermal == "nominal" ? "Cool" : "Thermal \(m.thermal)", symbol: "thermometer.medium", warn: m.thermal == "serious" || m.thermal == "critical")
                    badge("Up \(Duration.seconds(m.uptime).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2)))", symbol: "clock", warn: false)
                }
            }
        }
    }

    // MARK: Cards

    private func chartCard(_ title: String, symbol: String, value: String?, detail: String,
                           series: @escaping (SystemMetrics) -> Double?, max: Double) -> some View {
        let points = runtime.metricsHistory.compactMap { sample in series(sample.metrics).map { (sample.date, $0) } }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: symbol).font(.headline)
                Spacer()
                Text(value ?? "–").font(.system(size: 24, weight: .semibold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: value)
            }
            Chart(points, id: \.0) { point in
                AreaMark(x: .value("Time", point.0), y: .value(title, point.1))
                    .foregroundStyle(LinearGradient(colors: [accent.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", point.0), y: .value(title, point.1))
                    .foregroundStyle(accent).interpolationMethod(.monotone)
            }
            .chartYScale(domain: 0...max)
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(values: [0, max / 2, max]) { AxisGridLine() } }
            .frame(height: 70)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var networkCard: some View {
        let inbound = runtime.metricsHistory.compactMap { s in s.metrics.networkIn.map { (s.date, $0, "Down") } }
        let outbound = runtime.metricsHistory.compactMap { s in s.metrics.networkOut.map { (s.date, $0, "Up") } }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label("Network", systemImage: "network").font(.headline)
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text("↓ \(rate(runtime.metrics?.networkIn))").font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("↑ \(rate(runtime.metrics?.networkOut))").font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Chart(inbound + outbound, id: \.0) { point in
                LineMark(x: .value("Time", point.0), y: .value("Bytes/s", point.1))
                    .foregroundStyle(by: .value("Direction", point.2))
                    .interpolationMethod(.monotone)
            }
            .chartForegroundStyleScale(["Down": accent, "Up": Color.secondary])
            .chartLegend(.hidden)
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks { AxisGridLine() } }
            .frame(height: 70)
            Text("All interfaces except loopback").font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var storageCard: some View {
        let m = runtime.metrics
        let used = m.map { Double($0.diskTotal - min($0.diskFree, $0.diskTotal)) / Double(max(1, $0.diskTotal)) } ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Startup disk", systemImage: "internaldrive").font(.headline)
                Spacer()
                Text(m.map { "\(bytes($0.diskFree)) free of \(bytes($0.diskTotal))" } ?? "…").foregroundStyle(.secondary).monospacedDigit()
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08))
                    RoundedRectangle(cornerRadius: 6).fill(used > 0.9 ? Color.red : used > 0.75 ? Color.orange : accent)
                        .frame(width: geometry.size.width * used)
                        .animation(.easeInOut, value: used)
                }
            }
            .frame(height: 14)
            HStack {
                Text("\(Int((used * 100).rounded()))% used").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Storage Settings…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!)
                }
                .buttonStyle(.link).font(.caption)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder private var batteryCard: some View {
        if let m = runtime.metrics, let battery = m.battery {
            HStack(spacing: 18) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 7)
                    Circle().trim(from: 0, to: Double(battery.percent) / 100)
                        .stroke(battery.percent <= 20 ? Color.red : Color.green, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: battery.onBattery ? "battery.75percent" : "bolt.fill").foregroundStyle(.secondary)
                }
                .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Battery \(battery.percent)%").font(.headline)
                    Text(battery.onBattery ? "On battery" : "On power adapter").foregroundStyle(.secondary)
                    if m.lowPowerMode { Label("Low Power Mode", systemImage: "leaf.fill").font(.caption).foregroundStyle(.green) }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    if let health = m.batteryHealth { stat("Health", health) }
                    if let cycles = m.batteryCycles { stat("Cycles", "\(cycles)") }
                    stat("Barista stops at", runtime.session.batteryThreshold == 0 ? "Never" : "\(runtime.session.batteryThreshold)%")
                }
            }
            .padding(16)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    // MARK: Pieces

    private func stat(_ title: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
        .font(.callout)
    }
    private func badge(_ text: String, symbol: String, warn: Bool) -> some View {
        Label(text, systemImage: symbol).font(.caption.weight(.medium))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background((warn ? Color.orange : Color.primary).opacity(warn ? 0.18 : 0.06), in: Capsule())
            .foregroundStyle(warn ? .orange : .secondary)
    }
    private func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }
    private func bytes(_ value: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory) }
    private func rate(_ value: Double?) -> String {
        guard let value else { return "–" }
        return ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .binary) + "/s"
    }
    /// The chip name, such as "Apple M4 Pro".
    static let chip: String = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0)
        return String(decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }()
}
