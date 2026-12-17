import BaristaShared
import SwiftUI
import WidgetKit

private struct Status: TimelineEntry {
    let date: Date
    var awake: Bool?
    var end: Date?
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Status { Status(date: .now, awake: true) }

    func getSnapshot(in context: Context, completion: @escaping (Status) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entries()[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Status>) -> Void) {
        completion(Timeline(entries: entries(), policy: .after(Date().addingTimeInterval(900))))
    }

    private func entries() -> [Status] {
        let now = Date()
        let group = Bundle.main.object(forInfoDictionaryKey: "BaristaAppGroup") as? String
        guard let snapshot = WidgetStore.shared(appGroup: group)?.load(),
              abs(snapshot.generatedAt.timeIntervalSince(now)) < 120 else { return [Status(date: now)] }
        let end = snapshot.timer?.endsAt
        let stale = snapshot.generatedAt.addingTimeInterval(120)
        guard (end ?? stale) > now else { return [Status(date: now)] }
        return [Status(date: now, awake: snapshot.awake, end: end), Status(date: min(stale, end ?? stale))]
    }
}

@main
struct WatchStatus: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "BaristaWatchStatus", provider: Provider()) { entry in
            Group {
                if let awake = entry.awake {
                    if let end = entry.end { Text(end, style: .timer).monospacedDigit() }
                    else { Label(awake ? "Awake" : "Resting", systemImage: awake ? "cup.and.saucer.fill" : "moon") }
                } else { Label("Refresh", systemImage: "arrow.clockwise") }
            }
            .privacySensitive()
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Barista")
        .description("Last awake status from your iPhone.")
        .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular])
    }
}
