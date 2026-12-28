import BaristaCore
import Charts
import SwiftUI

enum ActivityMeasure: String, CaseIterable {
    case time = "Time", tokens = "Tokens", cost = "Cost"

    func value(_ point: UsageSummary) -> Double {
        switch self {
        case .time: Double(point.seconds) / 3600
        case .tokens: Double(point.tokens)
        case .cost: point.cost ?? 0
        }
    }

    func label(_ point: UsageSummary) -> String {
        switch self {
        case .time: UsageReport.formatDuration(point.seconds)
        case .tokens: point.tokens.formatted(.number.notation(.compactName))
        case .cost: UsageReport.formatCost(point.cost)
        }
    }

    var axis: String {
        switch self {
        case .time: "Hours"
        case .tokens: "Tokens"
        case .cost: "USD"
        }
    }
}

/// Resize to available space. Very narrow windows scroll by week.
struct ActivityHeatMap: View {
    let days: [Date: UsageSummary]
    let measure: ActivityMeasure
    var weeks = 52
    var open: (Date) -> Void
    @State private var hover: String?

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let peak = max(0.000001, days.values.map(measure.value).max() ?? 0)
        VStack(alignment: .leading, spacing: 6) {
            Text(hover ?? "Last \(weeks) weeks · Select a day to open Activity").foregroundStyle(.secondary).font(.caption)
            GeometryReader { geometry in
                let pitch = max(10, min(19, floor((geometry.size.width - 20) / CGFloat(weeks))))
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<weeks, id: \.self) { i in
                            let first = calendar.date(byAdding: .weekOfYear, value: i + 1 - weeks, to: start) ?? start
                            VStack(spacing: 0) {
                                Text(calendar.component(.day, from: first) <= 7 ? first.formatted(.dateTime.month(.abbreviated)) : "")
                                    .font(.caption2).fixedSize().frame(width: pitch, height: 18, alignment: .leading)
                                ForEach(0..<7, id: \.self) { offset in
                                    let date = calendar.date(byAdding: .day, value: offset, to: first) ?? first
                                    if date <= today { square(date, peak: peak, pitch: pitch) }
                                }
                            }
                        }
                    }.padding(.trailing, 20)
                }
            }.frame(height: 165)
        }
    }

    private func square(_ date: Date, peak: Double, pitch: CGFloat) -> some View {
        let value = days[date].map(measure.value) ?? 0
        let text = date.formatted(date: .abbreviated, time: .omitted) + " · " + (days[date].map(measure.label) ?? "No activity")
        return Button { open(date) } label: {
            RoundedRectangle(cornerRadius: 2)
                .fill(value > 0 ? CoffeeTheme.accent.opacity(0.22 + 0.78 * min(1, value / peak)) : Color.primary.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(hover == text ? Color.primary : .clear))
                .padding(1).frame(width: pitch, height: pitch)
        }.buttonStyle(.plain).onHover { inside in
            if inside { hover = text } else if hover == text { hover = nil }
        }.accessibilityLabel(text).help(text)
    }
}

struct ActivityChart: View {
    let data: UsageSelection
    let measure: ActivityMeasure
    var height: CGFloat = 142
    let select: (Date) -> Void

    var body: some View {
        let hourly = !data.hours.isEmpty && data.days.count <= 1
        let values = hourly ? data.hours : data.days
        let dates = values.keys.sorted()
        let stacked = !hourly && measure != .time && dates.count > 1
        if values.values.contains(where: { measure.value($0) > 0 }) {
            Chart {
                if stacked {
                    ForEach(UsageAgent.allCases, id: \.self) { agent in
                        if let series = data.dailyAgents[agent] {
                            ForEach(dates, id: \.self) { date in
                                AreaMark(x: .value("Day", date),
                                         y: .value(measure.axis, series[date].map(measure.value) ?? 0))
                                    .foregroundStyle(by: .value("Agent", agent.displayName)).opacity(0.75)
                            }
                        }
                    }
                } else {
                    ForEach(dates, id: \.self) { date in
                        BarMark(x: .value("Date", date, unit: hourly ? .hour : .day),
                                y: .value(measure.axis, values[date].map(measure.value) ?? 0))
                            .foregroundStyle(CoffeeTheme.accent.gradient).cornerRadius(3)
                    }
                }
            }
            .chartForegroundStyleScale(["Claude Code": CoffeeTheme.accent, "Codex": Color.teal, "Cursor": Color.indigo])
            .chartLegend(.hidden)
            .chartYAxisLabel(measure.axis)
            .workspaceChange(measure)
            .workspaceChange(data.end)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle()).onTapGesture { point in
                        let frame = geometry[proxy.plotAreaFrame]
                        if frame.contains(point), let date: Date = proxy.value(atX: point.x - frame.minX) {
                            if hourly { select(Calendar.current.startOfDay(for: date)) }
                            else if let day = dates.min(by: { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }) {
                                select(day)
                            }
                        }
                    }
                }
            }
            .frame(height: height)
            if stacked {
                HStack {
                    ForEach(UsageAgent.allCases, id: \.self) { agent in
                        if data.dailyAgents[agent] != nil {
                            HStack(spacing: 4) {
                                Circle().fill(agent == .claude ? CoffeeTheme.accent : AgentStyle.color(agent))
                                    .frame(width: 8, height: 8)
                                Text(agent.displayName).font(.caption)
                            }
                        }
                    }
                }
            }
        } else {
            Label("No \(measure.rawValue.lowercased()) data for this selection", systemImage: "chart.bar")
                .foregroundStyle(.secondary).padding(.vertical, 8)
        }
    }
}
