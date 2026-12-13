import BaristaShared
import SwiftUI

let coffee = Color(red: 0.78, green: 0.35, blue: 0.17)
let espresso = Color(red: 0.07, green: 0.05, blue: 0.04)

@main
struct BaristaPhoneApp: App {
    @State private var store = CompanionStore()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .preferredColorScheme(.dark)
                .tint(coffee)
        }
    }
}

struct RootView: View {
    @Environment(CompanionStore.self) private var store
    var body: some View {
        TabView {
            Tab("Now", systemImage: "cup.and.saucer.fill") { NavigationStack { NowView() } }
            Tab("Limits", systemImage: "gauge.with.dots.needle.50percent") { NavigationStack { LimitsView() } }
            Tab("Computers", systemImage: "laptopcomputer.and.iphone") { NavigationStack { ComputersView() } }
        }
        .task {
            await store.refresh()
            // Status every 15 seconds while open; push notifications cover the rest (see the spec).
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                await store.refresh()
            }
        }
    }
}

// MARK: Now

struct NowView: View {
    @Environment(CompanionStore.self) private var store
    @State private var minutes = 60

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                if store.isDemo { DemoBanner() }
                if let computer = store.selected {
                    ComputerHeader(computer: computer)
                    BrewRing(snapshot: computer.snapshot, minutes: minutes,
                             start: { Task { await store.send(.start(seconds: minutes == 0 ? nil : TimeInterval(minutes * 60))) } },
                             stop: { Task { await store.send(.stop) } })
                    if computer.snapshot?.timer == nil {
                        DurationPicker(minutes: $minutes)
                    } else if computer.snapshot?.timer?.indefinite == false {
                        HStack {
                            pill("+15 min") { addMinutes(15, computer) }
                            pill("+1 hour") { addMinutes(60, computer) }
                        }
                    }
                    TasksCard(tasks: computer.snapshot?.tasks ?? [])
                } else {
                    ContentUnavailableView("No computers yet", systemImage: "laptopcomputer.slash",
                                           description: Text("Pair a computer from the Computers tab."))
                }
            }
            .padding()
        }
        .background(espresso.ignoresSafeArea())
        .navigationTitle("Barista")
        .refreshable { await store.refresh() }
    }

    private func addMinutes(_ extra: Int, _ computer: Computer) {
        let left = computer.snapshot?.timer?.endsAt.map { max(0, $0.timeIntervalSinceNow) } ?? 0
        Task { await store.send(.start(seconds: left + TimeInterval(extra * 60))) }
    }
    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(coffee.opacity(0.18), in: Capsule())
            .foregroundStyle(coffee)
    }
}

struct DemoBanner: View {
    var body: some View {
        Label("Demo data. Pair a computer to see yours.", systemImage: "sparkles")
            .font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ComputerHeader: View {
    let computer: Computer
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: computer.symbol).font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(computer.name).font(.headline)
                HStack(spacing: 5) {
                    Circle().fill(computer.snapshot?.awake == true ? .green : .secondary).frame(width: 7, height: 7)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }
    private var status: String {
        guard computer.online else { return "Offline" }
        return computer.snapshot?.awake == true ? "Awake" : "Can sleep"
    }
}

/// The same hero as the Mac panel: BREW to start, a draining ring and countdown while awake.
struct BrewRing: View {
    let snapshot: WidgetSnapshot?
    let minutes: Int
    let start: () -> Void
    let stop: () -> Void

    var body: some View {
        let timer = snapshot?.timer
        Button {
            timer == nil ? start() : stop()
        } label: {
            ZStack {
                Circle().fill(RadialGradient(colors: [coffee.opacity(timer == nil ? 0.12 : 0.28), .clear],
                                             center: .center, startRadius: 10, endRadius: 160))
                Circle().stroke(.white.opacity(0.08), lineWidth: 10)
                if let timer {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let left = timer.endsAt.map { max(0, $0.timeIntervalSince(context.date)) }
                        ZStack {
                            Circle().trim(from: 0, to: timer.indefinite ? 1 : min(1, (left ?? 0) / max(1, (left ?? 0) + 60 * 15)))
                                .stroke(AngularGradient(colors: [coffee.opacity(0.6), coffee, Color(red: 0.95, green: 0.62, blue: 0.38)], center: .center),
                                        style: StrokeStyle(lineWidth: 10, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            VStack(spacing: 6) {
                                if let end = timer.endsAt {
                                    Text(end, style: .timer).font(.system(size: 52, weight: .semibold, design: .rounded)).monospacedDigit()
                                    Text("until \(end.formatted(date: .omitted, time: .shortened))").font(.footnote).foregroundStyle(.secondary)
                                } else {
                                    Text("∞").font(.system(size: 72, weight: .semibold, design: .rounded))
                                }
                                Text("TAP TO STOP").font(.caption2.weight(.bold)).tracking(1.4).foregroundStyle(coffee).padding(.top, 4)
                            }
                        }
                    }
                } else {
                    Circle().stroke(coffee, lineWidth: 3)
                    VStack(spacing: 6) {
                        Text("BREW").font(.system(size: 56, weight: .bold, design: .rounded)).tracking(3)
                        Text(minutes == 0 ? "UNTIL STOPPED" : minutes < 60 ? "\(minutes) MINUTES" : "\(minutes / 60) HOUR\(minutes == 60 ? "" : "S")")
                            .font(.caption.weight(.bold)).tracking(1.4).foregroundStyle(coffee)
                    }
                }
            }
            .frame(width: 260, height: 260)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact, trigger: timer == nil)
        .accessibilityLabel(timer == nil ? "Keep awake" : "Stop timer")
    }
}

struct DurationPicker: View {
    @Binding var minutes: Int
    private let options = [(15, "15m"), (60, "1h"), (240, "4h"), (0, "∞")]
    var body: some View {
        HStack(spacing: 10) {
            ForEach(options, id: \.0) { value, label in
                Button(label) { minutes = value }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(minutes == value ? coffee.opacity(0.22) : .white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(minutes == value ? coffee : .clear, lineWidth: 1.5))
                    .foregroundStyle(minutes == value ? coffee : .primary)
            }
        }
    }
}

struct TasksCard: View {
    let tasks: [WidgetSnapshot.Task]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("KEEPING IT AWAKE").font(.caption.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
            if tasks.isEmpty {
                Text("No agents, commands, or apps right now.").foregroundStyle(.secondary)
            }
            ForEach(tasks) { task in
                HStack {
                    Image(systemName: symbol(task.kind)).foregroundStyle(coffee).frame(width: 24)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(task.title)
                        if let progress = task.progress { ProgressView(value: progress) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }
    private func symbol(_ kind: WidgetSnapshot.TaskKind) -> String {
        switch kind {
        case .agent: "sparkles"
        case .command: "terminal"
        case .app: "app"
        case .scheduled: "calendar"
        }
    }
}

// MARK: Limits

struct LimitsView: View {
    @Environment(CompanionStore.self) private var store
    var body: some View {
        List {
            let limits = store.selected?.snapshot?.limits ?? []
            if limits.isEmpty {
                ContentUnavailableView("No limits yet", systemImage: "gauge.with.dots.needle.0percent",
                                       description: Text("Connect Claude Code or Codex in Barista on your computer."))
            }
            ForEach(limits) { limit in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(limit.name) · \(limit.label)").font(.headline)
                        Spacer()
                        Text("\(Int(limit.usedPercent.rounded()))%").monospacedDigit()
                            .foregroundStyle(limit.pace == "over" ? .orange : .secondary)
                    }
                    ProgressView(value: min(limit.usedPercent, 100), total: 100)
                        .tint(limit.usedPercent >= 95 ? .red : limit.pace == "over" ? .orange : coffee)
                    if let reset = limit.resetsAt {
                        Text(limit.pace == "over" ? "Running out early · resets \(reset, style: .relative)" : "Resets \(reset, style: .relative)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle("Limits")
        .refreshable { await store.refresh() }
    }
}

// MARK: Computers

struct ComputersView: View {
    @Environment(CompanionStore.self) private var store
    @State private var pairing = false
    var body: some View {
        @Bindable var store = store
        List {
            Section {
                ForEach(store.computers) { computer in
                    Button { store.selectedID = computer.id } label: {
                        HStack {
                            Image(systemName: computer.symbol).frame(width: 28)
                            VStack(alignment: .leading) {
                                Text(computer.name)
                                Text(computer.online ? (computer.snapshot?.awake == true ? "Awake" : "Can sleep") : "Offline")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if computer.id == store.selected?.id { Image(systemName: "checkmark").foregroundStyle(coffee) }
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
            Section {
                Button { pairing = true } label: { Label("Pair a computer", systemImage: "qrcode.viewfinder") }
            } footer: {
                Text("On your computer, open Barista Settings → Phone and scan the code. Your phone can start and stop keeping awake and see sessions and limits. It can't run commands or see your screen.")
            }
        }
        .navigationTitle("Computers")
        .sheet(isPresented: $pairing) { PairingView() }
    }
}

struct PairingView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label("Pairing is coming", systemImage: "qrcode")
            } description: {
                Text("Barista on your computer doesn't offer phone pairing yet. It needs an encrypted relay so your computer never opens a network port. Until then, this app shows demo data.")
            }
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
