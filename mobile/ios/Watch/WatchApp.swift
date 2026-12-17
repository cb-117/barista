import BaristaShared
import SwiftUI

@main
struct BaristaWatchApp: App {
    @State private var store = CompanionStore()
    var body: some Scene {
        WindowGroup {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                ScrollView {
                    VStack(spacing: 10) {
                        if let snapshot = store.selected?.snapshot {
                            Label(snapshot.awake ? "Awake" : "Can sleep", systemImage: "cup.and.saucer.fill")
                                .foregroundStyle(.orange)
                            if let end = snapshot.timer?.endsAt {
                                Text(end, style: .timer).font(.title).monospacedDigit()
                            } else if snapshot.timer?.indefinite == true {
                                Text("Until stopped")
                            }
                            Text("\(snapshot.tasks.count) active tasks")
                            if let limit = snapshot.limits.max(by: { $0.usedPercent < $1.usedPercent }) {
                                Text("\(limit.name) · \(Int(limit.usedPercent))%").font(.caption)
                                ProgressView(value: min(1, limit.usedPercent / 100)).tint(.orange)
                            }
                            Button(snapshot.timer == nil ? "Request 1 hour" : "Request stop") { store.requestTimer() }
                            if let error = store.error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                        } else {
                            ContentUnavailableView("Refresh on iPhone", systemImage: "iphone",
                                description: Text("Open Barista to pair or refresh your computer."))
                        }
                    }
                }
            }
        }
    }
}
