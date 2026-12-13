import BaristaCore
import SwiftUI

/// One square per day for the last `weeks` weeks, darker for more active time. Hover for the day's
/// numbers; switch between time, tokens, and cost; click to open History.
struct ActivityHeatMap: View {
    let report: UsageReport?
    var weeks = 26
    var open: () -> Void = {}
    @State private var measure: Measure = .time
    @State private var hovered: Day?

    enum Measure: String, CaseIterable { case time = "Time", tokens = "Tokens", cost = "Cost" }
    struct Day: Hashable {
        let date: Date
        let seconds: Int
        let tokens: Int
        let cost: Double
    }

    private let cell: CGFloat = 12
    private let gap: CGFloat = 3

    var body: some View {
        let days = self.days
        let peak = max(1, days.map(value).max() ?? 1)
        let columns = stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Activity", systemImage: "square.grid.3x3.fill").font(.headline)
                Spacer()
                Picker("", selection: $measure) { ForEach(Measure.allCases, id: \.self) { Text($0.rawValue) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 190)
            }
            HStack(alignment: .top, spacing: gap) {
                VStack(alignment: .trailing, spacing: gap) {
                    ForEach(0..<7, id: \.self) { row in
                        Text(row % 2 == 1 ? Calendar.current.shortWeekdaySymbols[(row + Calendar.current.firstWeekday - 1) % 7] : "")
                            .font(.system(size: 9)).foregroundStyle(.secondary).frame(height: cell)
                    }
                }
                .padding(.top, 14)
                Group {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: gap) {
                            ForEach(columns.indices, id: \.self) { index in
                                let first = columns[index].first?.date
                                Text(first.flatMap { Calendar.current.component(.day, from: $0) <= 7 ? $0.formatted(.dateTime.month(.abbreviated)) : nil } ?? "")
                                    .font(.system(size: 9)).foregroundStyle(.secondary).fixedSize().frame(width: cell, alignment: .leading)
                            }
                        }
                        .frame(height: 12)
                        HStack(alignment: .top, spacing: gap) {
                            ForEach(columns.indices, id: \.self) { index in
                                VStack(spacing: gap) {
                                    ForEach(columns[index], id: \.self) { day in square(day, peak: peak) }
                                }
                            }
                        }
                    }
                }
            }
            HStack(spacing: 6) {
                Text(hovered.map(describe) ?? summary(days)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .contentTransition(.numericText())
                Spacer()
                Text("Less").font(.caption2).foregroundStyle(.secondary)
                ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2.5).fill(color(level)).frame(width: 10, height: 10)
                }
                Text("More").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func square(_ day: Day, peak: Double) -> some View {
        let level = value(day) / peak
        let future = day.date > Date()
        return RoundedRectangle(cornerRadius: 2.5)
            .fill(future ? Color.clear : color(level))
            .frame(width: cell, height: cell)
            .overlay(RoundedRectangle(cornerRadius: 2.5).stroke(hovered == day ? Color.primary : .clear, lineWidth: 1.5))
            .scaleEffect(hovered == day ? 1.25 : 1)
            .animation(.snappy(duration: 0.15), value: hovered)
            .onHover { inside in
                guard !future else { return }
                if inside { hovered = day } else if hovered == day { hovered = nil }
            }
            .onTapGesture { if !future { open() } }
            .help(future ? "" : describe(day))
    }

    private func color(_ level: Double) -> Color {
        level <= 0 ? Color.primary.opacity(0.07) : CoffeeTheme.accent.opacity(0.25 + 0.75 * min(1, level))
    }
    private func value(_ day: Day) -> Double {
        switch measure {
        case .time: Double(day.seconds)
        case .tokens: Double(day.tokens)
        case .cost: day.cost
        }
    }
    private func describe(_ day: Day) -> String {
        let time = Duration.seconds(day.seconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
        return "\(day.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())): \(time) active · \(day.tokens.formatted(.number.notation(.compactName))) tokens · \(day.cost.formatted(.currency(code: "USD").precision(.fractionLength(0))))"
    }
    private func summary(_ days: [Day]) -> String {
        let active = days.filter { $0.seconds > 0 }.count
        let total = days.reduce(0) { $0 + $1.seconds }
        return "\(active) active days · \(Duration.seconds(total).formatted(.units(allowed: [.hours], width: .narrow))) in \(weeks) weeks"
    }

    /// Every day from the start of the week `weeks` ago through the end of this week, with each
    /// project's days added together.
    private var days: [Day] {
        var totals: [String: (Int, Int, Double)] = [:]
        for project in report?.periods.first(where: { $0.period == .all })?.projects ?? [] {
            for day in project.days {
                let current = totals[day.date] ?? (0, 0, 0)
                totals[day.date] = (current.0 + day.activeSeconds, current.1 + day.totalTokens, current.2 + day.estimatedCost)
            }
        }
        let calendar = Calendar.current
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: Date())?.start ?? calendar.startOfDay(for: Date())
        guard let start = calendar.date(byAdding: .weekOfYear, value: -(weeks - 1), to: thisWeek) else { return [] }
        let key = DateFormatter()
        key.dateFormat = "yyyy-MM-dd"
        return (0..<(weeks * 7)).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let value = totals[key.string(from: date)] ?? (0, 0, 0)
            return Day(date: date, seconds: value.0, tokens: value.1, cost: value.2)
        }
    }
}
