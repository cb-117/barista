import Foundation

/// The only representation accepted by the macOS export renderers. Intentionally
/// excludes limits, raw identifiers, paths, prompt contents and unselected rows.
public struct UsageExport: Sendable {
    public let range: String
    public let headings = ["Group", "Name", "Active (s)", "Sessions", "Tokens", "Unpriced", "API estimate (USD)"]
    public let rows: [[String]]
    public static let note = "API list price estimates exclude unpriced tokens. Subscription charges are separate."

    public init(_ data: UsageSelection, names: Bool) {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.dateFormat = "yyyy-MM-dd"
        let last = data.end.addingTimeInterval(-0.001)
        range = data.start.map { format.string(from: $0) + " to " + format.string(from: max($0, last)) } ?? "All time"
        func cells(_ kind: String, _ name: String, _ value: UsageSummary) -> [String] {
            [kind, name, data.measuresTime ? String(value.seconds) : "", String(value.sessions), String(value.tokens),
             String(value.unpriced), value.cost.map { String(format: "%.6f", $0) } ?? ""]
        }
        var result = [cells("Total", range, data.total)]
        for (idx, entry) in data.projects.sorted(by: { $0.key < $1.key }).enumerated() {
            let label = UsageSelection.projectLabel(entry.key)
            let safe = !label.contains("/") && !label.contains("\\") && label.rangeOfCharacter(from: .controlCharacters) == nil
            result.append(cells("Project", names && safe ? label : "Project \(idx + 1)", entry.value))
        }
        for (agent, usage) in data.agents.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            result.append(cells("Agent", agent.displayName, usage))
        }
        for (date, usage) in data.days.sorted(by: { $0.key < $1.key }) {
            result.append(cells("Day", format.string(from: date), usage))
        }
        rows = result
    }

    public var csv: String {
        ([headings] + rows).map { row in
            row.map { text in
                let leading = text.trimmingCharacters(in: .whitespacesAndNewlines).first
                let prefix = leading.map { "=+-@".contains($0) } == true ? "'" : ""
                return "\"" + prefix + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
    }

    public var html: String {
        func row(_ values: [String], tag: String) -> String {
            "<tr>" + values.map { value in
                let text = value.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                return "<\(tag)>\(text)</\(tag)>"
            }.joined() + "</tr>"
        }
        return """
        <!doctype html><html lang="en"><meta charset="utf-8"><title>Barista usage</title>
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <style>body{color-scheme:light dark;font:15px system-ui;max-width:66rem;margin:4vw auto;padding:1rem}
        table{width:100%;border-collapse:collapse;font-variant-numeric:tabular-nums}
        th,td{padding:.6rem;text-align:right;border-bottom:1px solid #9995}
        :is(td,th):nth-child(-n+2){text-align:left}tbody tr:first-child{font-weight:bold;background:#ec882522}
        tbody tr:hover{background:#9992}</style><h1>Barista usage · \(range)</h1><p>\(Self.note)</p>
        <table><thead>\(row(headings, tag: "th"))</thead><tbody>\(rows.map { row($0, tag: "td") }.joined())</tbody></table></html>
        """
    }
}
