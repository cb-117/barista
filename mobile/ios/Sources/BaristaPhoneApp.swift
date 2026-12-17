import BaristaShared
import SwiftUI

let coffee = Color(red: 0.78, green: 0.35, blue: 0.17)
let espresso = Color(uiColor: .systemGroupedBackground)

@main
struct BaristaPhoneApp: App {
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var delegate
    @State private var store = PushDelegate.store
    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .tint(coffee)
        }
    }
}

struct RootView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(CompanionStore.self) private var store
    var body: some View {
        TabView {
            Tab("Now", systemImage: "cup.and.saucer.fill") { NavigationStack { NowView() } }
            Tab("Limits", systemImage: "gauge.with.dots.needle.50percent") { NavigationStack { LimitsView() } }
            Tab("Computers", systemImage: "laptopcomputer.and.iphone") { NavigationStack { ComputersView() } }
        }
        .alert("Barista", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: { Text(store.error ?? "") }
        .confirmationDialog("Timer request from Apple Watch", isPresented: Binding(
            get: { store.watchDate != nil }, set: { if !$0 { store.watchDate = nil } })) {
            if let date = store.watchDate, let selected = store.selected, selected.snapshot?.generatedAt == date {
                let starting = selected.snapshot?.timer == nil
                Button(starting ? "Start one hour on \(selected.name)" : "Stop timer on \(selected.name)") {
                    Task {
                        guard store.selected?.snapshot?.generatedAt == date else { return }
                        await store.send(starting ? .start(minutes: 60) : .stopTimer)
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .task {
            if store.wakeID != nil { UIApplication.shared.registerForRemoteNotifications() }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            await store.refresh()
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
    @State private var confirmStop = false

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                if let computer = store.selected {
                    ComputerHeader(computer: computer)
                    if let snapshot = computer.snapshot, let state = computer.state {
                        if let battery = state.battery {
                            Label("Battery \(battery)%", systemImage: "battery.75percent")
                        }
                        if state.control {
                            Group {
                                BrewRing(snapshot: snapshot, minutes: minutes,
                                         start: { Task { await store.send(.start(minutes: minutes)) } },
                                         stop: { Task { await store.send(.stopTimer) } })
                                if snapshot.timer == nil {
                                    DurationPicker(minutes: $minutes)
                                } else if snapshot.timer?.indefinite == false {
                                    HStack {
                                        pill("+15 min") { Task { await store.send(.extend(minutes: 15)) } }
                                        pill("+30 min") { Task { await store.send(.extend(minutes: 30)) } }
                                        pill("+1 hour") { Task { await store.send(.extend(minutes: 60)) } }
                                    }
                                }
                            }.disabled(store.busy)
                        } else {
                            if let end = snapshot.timer?.endsAt { Text(end, style: .timer).font(.largeTitle).monospacedDigit() }
                            Text("Read only. Enable controls on your computer to manage timers.").font(.callout)
                        }
                        TasksCard(tasks: snapshot.tasks)
                        if state.control && snapshot.awake {
                            Button("Stop all awake sessions…", role: .destructive) { confirmStop = true }
                                .disabled(store.busy)
                                .confirmationDialog("Stop all awake sessions? Work keeps running.", isPresented: $confirmStop) {
                                    Button("Stop all", role: .destructive) { Task { await store.send(.stopAll) } }
                                }
                        }
                        if !state.history.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Recent sessions").font(.headline)
                                ForEach(state.history.indices, id: \.self) { index in
                                    let entry = state.history[index]
                                    HStack {
                                        Text(entry.reason)
                                        Spacer()
                                        Text(entry.ended, style: .relative).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    } else {
                        ContentUnavailableView("Status unavailable", systemImage: "wifi.slash",
                            description: Text("Check the relay and computer. Pull down to refresh."))
                    }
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

    private func pill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(coffee.opacity(0.18), in: Capsule())
            .foregroundStyle(coffee)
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
                    .background(minutes == value ? coffee.opacity(0.22) : .secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(minutes == value ? coffee : .clear, lineWidth: 1.5))
                    .foregroundStyle(minutes == value ? coffee : .primary)
            }
        }
    }
}

struct TasksCard: View {
    @Environment(CompanionStore.self) private var store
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
                    if store.selected?.state?.control == true {
                        Spacer()
                        Button("Stop hold") { Task { await store.send(.stopTask(id: task.id)) } }
                            .font(.caption).disabled(store.busy)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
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
                                       description: Text("Enable usage sharing on your computer, then refresh."))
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
            if let selected = store.selected, selected.online, let usage = selected.state?.usage, !usage.isEmpty {
                Section("Usage · API price estimates") {
                    ForEach(usage.indices, id: \.self) { index in
                        let row = usage[index]
                        LabeledContent("\(row.period) · \(row.agent)") {
                            Text("\(row.tokens) tokens · \(row.cost?.formatted(.currency(code: "USD")) ?? "No price")")
                                .monospacedDigit()
                        }
                    }
                }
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
    @State private var removal: String?
    var body: some View {
        @Bindable var store = store
        List {
            Section {
                ForEach(store.computers) { computer in
                    Button { Task { await store.select(computer.id) } } label: {
                        HStack {
                            Image(systemName: computer.symbol).frame(width: 28)
                            VStack(alignment: .leading) {
                                Text(computer.name)
                                Text(computer.id.prefix(6)).font(.caption2).foregroundStyle(.secondary)
                                Text(computer.online ? (computer.snapshot?.awake == true ? "Awake" : "Can sleep") : "Offline")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if computer.id == store.selected?.id { Image(systemName: "checkmark").foregroundStyle(coffee) }
                        }
                    }
                    .foregroundStyle(.primary)
                    .swipeActions {
                        Button("Forget", role: .destructive) { removal = computer.id }
                    }
                }
            }.disabled(store.busy)
            Section {
                if let selected = store.selected, selected.state?.platform == "mac" || store.wakeID == selected.id {
                    Toggle("Background refresh for \(selected.name)", isOn: Binding(
                        get: { store.wakeID == selected.id }, set: { value in Task { await store.optIn(value) } })).disabled(store.busy)
                    Text("Optional. Shares this phone’s push token with the selected computer, its relay and Apple. Requires an operator-approved relay.").font(.caption)
                    if let fingerprint = store.fingerprint, store.wakeID == selected.id {
                        Text("Relay allowlist fingerprint").font(.caption)
                        Text(fingerprint).font(.caption2.monospaced()).textSelection(.enabled).privacySensitive()
                    }
                }
                Toggle("Live Activity for active sessions", isOn: $store.live)
                Toggle("Session and limit alerts", isOn: Binding(get: { store.alerts }, set: { value in
                    Task { await store.setAlerts(value) }
                }))
                Text("Changes are detected while Barista is open. Timer reminders use the last known end time.").font(.caption)
            }
            Section {
                Button { pairing = true } label: { Label("Pair a computer", systemImage: "qrcode.viewfinder") }
            } footer: {
                Text("On your computer, open Barista Settings → Phone and scan the code. Your phone can start and stop keeping awake and see sessions and limits. It can't run commands or see your screen.")
            }
        }
        .navigationTitle("Computers")
        .confirmationDialog("Forget this computer? Remove this phone on the computer to revoke access.",
                            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })) {
            Button("Forget", role: .destructive) { if let removal { Task { await store.remove(removal) } } }
        } message: {
            Text("Barista will try to clear background refresh first. If the computer is offline, its route can remain active for up to 24 hours.")
        }
        .sheet(isPresented: $pairing) { PairingView() }
    }
}
