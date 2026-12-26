@testable import BaristaCore
import Foundation

func usageDateChecks() {
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let whole = ISO8601DateFormatter()
    func check(_ text: String) {
        let expected = fractional.date(from: text) ?? whole.date(from: text)
        precondition(UsageStore.parseDate(text) == expected, "Date mismatch for \(text)")
    }

    for text in [
        "1999-12-31T23:59:59Z", "2000-02-29T00:00:00.001Z", "2099-12-31T23:59:59.999Z",
        "2100-02-29T00:00:00Z", "2025-02-29T00:00:00Z", "2024-02-30T00:00:00.123Z",
        "2026-04-31T00:00:00Z", "2026-00-01T00:00:00Z", "2026-13-01T00:00:00Z",
        "2026-01-00T00:00:00Z", "2026-01-01T24:00:00Z", "2026-01-01T23:60:00Z",
        "2026-01-01T23:59:60Z", "2026-01-01T01:02:03+05:30", "2026-01-01T01:02:03.123-08:00",
        "2026-01-01T01:02:03.1Z", "2026-01-01T01:02:03.12Z", "2026-01-01T01:02:03.123456789Z",
        "2026-01-01T01:02:03.12xZ", "2026-01-01T01:02:03Z trailing", "", "☕️"
    ] { check(text) }

    // Exercise every year and month boundary, including leap years and
    // millisecond values that round differently near the Date reference epoch.
    for year in 2000...2099 {
        for month in 1...12 {
            check(String(format: "%04d-%02d-01T00:00:00Z", year, month))
        }
    }
    for ms in 0..<1000 {
        check(String(format: "20%02d-12-26T17:00:%02d.%03dZ", ms % 100, ms % 60, ms))
    }
}
