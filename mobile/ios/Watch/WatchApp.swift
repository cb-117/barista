import BaristaShared
import SwiftUI

private let coffee = Color(red: 0.78, green: 0.35, blue: 0.17)

@main
struct BaristaWatchApp: App {
    @State private var store = CompanionStore()
    var body: some Scene {
        WindowGroup {
            NavigationStack { WatchHome() }
                .environment(store)
                .tint(coffee)
        }
    }
}

/// One glance: your computer, a big brew button, the countdown, and your busiest limit.
struct WatchHome: View {
    @Environment(CompanionStore.self) private var store

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if let computer = store.selected {
                    Label(computer.name, systemImage: computer.symbol).font(.footnote).foregroundStyle(.secondary)
                    let timer = computer.snapshot?.timer
                    Button {
                        Task { await store.send(timer == nil ? .start(seconds: 3600) : .stop) }
                    } label: {
                        ZStack {
                            Circle().stroke(coffee.opacity(timer == nil ? 0.9 : 0.3), lineWidth: 4)
                            if let end = timer?.endsAt {
                                VStack(spacing: 0) {
                                    Text(end, style: .timer).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                                    Text("TAP TO STOP").font(.system(size: 9, weight: .bold)).foregroundStyle(coffee)
                                }
                            } else if timer?.indefinite == true {
                                Text("∞").font(.system(size: 40, weight: .semibold, design: .rounded))
                            } else {
                                VStack(spacing: 0) {
                                    Text("BREW").font(.system(size: 26, weight: .bold, design: .rounded))
                                    Text("1 HOUR").font(.system(size: 9, weight: .bold)).foregroundStyle(coffee)
                                }
                            }
                        }
                        .frame(width: 120, height: 120)
                    }
                    .buttonStyle(.plain)
                    .handGestureShortcut(.primaryAction)
                    if let limit = computer.snapshot?.limits.max(by: { $0.usedPercent < $1.usedPercent }) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(limit.name) · \(limit.label)").font(.caption2).foregroundStyle(.secondary)
                            ProgressView(value: min(limit.usedPercent, 100), total: 100).tint(limit.pace == "over" ? .orange : coffee)
                            Text("\(Int(limit.usedPercent))% used").font(.caption2)
                        }
                    }
                    if store.isDemo { Text("Demo data").font(.caption2).foregroundStyle(.secondary) }
                } else {
                    Text("Pair a computer in the Barista iPhone app.").font(.footnote).multilineTextAlignment(.center)
                }
            }
        }
        .navigationTitle("Barista")
        .task { await store.refresh() }
    }
}
