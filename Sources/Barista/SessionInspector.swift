import BaristaCore
import SwiftUI

struct SessionInspector: View {
    @ObservedObject var session: AwakeSession
    @ObservedObject var navigation: MainNavigation
    @AppStorage("privacyMode") private var privacy = false

    private struct Interval: Identifiable {
        let id, label: String
        let start, end: Date
        let live: Bool
    }
    private var intervals: [Interval] {
        let live = session.sessions.map { lease in
            Interval(id: lease.id, label: privacy ? lease.source.rawValue.capitalized : lease.title,
                     start: lease.startedAt, end: session.currentDate, live: true)
        }
        let past = session.history.map { item in
            Interval(id: item.id, label: privacy ? item.source.rawValue.capitalized : item.title,
                     start: item.startedAt, end: item.endedAt, live: false)
        }
        return live + past
    }

    var body: some View {
        let records = intervals
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(session.isActive ? "Keeping this Mac awake" : "This Mac can sleep").font(.headline)
                Text("Live sessions and the last 20 completions. Stopping a session leaves its work running.")
                    .foregroundStyle(.secondary)
                if records.isEmpty {
                    Text("No sessions recorded").foregroundStyle(.secondary)
                } else {
                    timeline(Array(records.prefix(10)))
                    ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                        DisclosureGroup(isExpanded: Binding(get: { navigation.sessionID == record.id }, set: {
                            navigation.sessionID = $0 ? record.id : nil
                        })) {
                            if let lease = session.sessions.first(where: { $0.id == record.id }) {
                                details(lease)
                            } else if let item = session.history.first(where: { $0.id == record.id }) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.reason.label).font(.headline)
                                    Text(item.startedAt.formatted() + " to " + item.endedAt.formatted())
                                    Text(item.isScheduled ? "Scheduled" : item.source.rawValue.capitalized)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } label: {
                            HStack {
                                Text("\(index + 1)").foregroundStyle(.secondary).monospacedDigit()
                                if let logo = VendorLogo.forSession(record.label) {
                                    VendorLogo(vendor: logo, fallback: "terminal", size: 16)
                                }
                                Text(record.label).lineLimit(1)
                                Spacer()
                                if record.live { Text("Live").foregroundStyle(CoffeeTheme.accent) }
                                Text(AwakeSession.formatTime(max(0, record.end.timeIntervalSince(record.start)))).monospacedDigit()
                            }
                        }
                        Divider()
                    }
                }
            }.workspaceChange(navigation.sessionID)
                .workspaceChange(records.map(\.id))
                .padding(22).frame(maxWidth: 990, alignment: .leading).frame(maxWidth: .infinity)
        }
    }

    private func timeline(_ spans: [Interval]) -> some View {
        let first = spans.map(\.start).min() ?? session.currentDate
        let last = spans.map(\.end).max() ?? session.currentDate
        let duration = max(1, last.timeIntervalSince(first))
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label("Concurrent sessions", systemImage: "chart.bar.xaxis").font(.headline)
                Spacer()
                Text("\(session.sessions.count) active").foregroundStyle(CoffeeTheme.accent).fontWeight(.medium)
            }
            if spans.count < intervals.count {
                Text("Showing \(spans.count) sessions in the timeline").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(spans) { span in
                Button {
                    navigation.sessionID = navigation.sessionID == span.id ? nil : span.id
                } label: {
                    HStack(spacing: 10) {
                        Text(span.label).font(.callout).lineLimit(1).frame(width: 155, alignment: .leading)
                        GeometryReader { geometry in
                            let left = geometry.size.width * max(0, span.start.timeIntervalSince(first)) / duration
                            let width = geometry.size.width * max(0, span.end.timeIntervalSince(span.start)) / duration
                            Capsule().fill(.primary.opacity(0.05))
                                .overlay(alignment: .leading) {
                                    Capsule().fill((span.live ? CoffeeTheme.accent : Color.secondary).gradient)
                                        .frame(width: max(3, width)).offset(x: min(max(0, geometry.size.width - 3), left))
                                        .workspaceChange(width)
                                }
                        }.frame(height: 10)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityValue(span.start.formatted() + " to " + span.end.formatted())
                .help(span.label)
            }
            HStack {
                Text(first.formatted(date: .abbreviated, time: .standard))
                Spacer()
                Text(last.formatted(date: .abbreviated, time: .standard))
            }.foregroundStyle(.secondary).font(.caption).monospacedDigit().padding(.leading, 165)
        }
        .padding(16).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
    }

    private func details(_ lease: CoffeeLease) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(lease.isScheduled ? "Scheduled hours" : lease.source.rawValue.capitalized).font(.headline)
            Text(lease.keepDisplayAwake ? "Keeps the display awake" : "Display may sleep")
            Text("Started \(lease.startedAt.formatted())")
            if let expiry = lease.expiresAt { Text("Expires \(expiry.formatted())") }
            if let limit = lease.hardDeadline { Text("Hard deadline \(limit.formatted())") }
            if lease.isTask { Text("Last heartbeat \(lease.lastHeartbeat.formatted())") }
            if let message = lease.message, !privacy { Text(message).lineLimit(3) }
            if let progress = lease.progress { ProgressView(value: progress).accessibilityLabel("Task progress") }
            Button("Stop this session") { session.cancel(id: lease.id) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
    }
}
