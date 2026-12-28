@testable import BaristaCore
import Foundation

/// The daily index behind the Mac dashboard prices requests exactly like the report, fast mode included.
func usageIndexChecks() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("barista-index-\(UUID().uuidString)")
    let keys = ["BARISTA_DATA_DIR", "CLAUDE_CONFIG_DIR", "CODEX_HOME", "BARISTA_CLAUDE_APP_DIR"]
    let previous = keys.map { ProcessInfo.processInfo.environment[$0] }
    for key in keys { setenv(key, home.appendingPathComponent(key).path, 1) }
    defer {
        for (key, value) in zip(keys, previous) { if let value { setenv(key, value, 1) } else { unsetenv(key) } }
        try? FileManager.default.removeItem(at: home)
    }
    let folder = home.appendingPathComponent("CLAUDE_CONFIG_DIR/projects/sample")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let now = Date()
    let time = ISO8601DateFormatter().string(from: now.addingTimeInterval(-1800))
    let lines = ["fast", "standard"].map { speed in
        #"{"type":"assistant","timestamp":"\#(time)","sessionId":"s","cwd":"/sample/app","requestId":"\#(speed)","message":{"id":"\#(speed)","model":"claude-opus-5-6","usage":{"input_tokens":1000000,"output_tokens":0,"speed":"\#(speed)"}}}"#
    }
    try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: folder.appendingPathComponent("s.jsonl"))
    let report = UsageStore.report(periods: [.all], now: now)
    let expected = report.periods[0].agents.first { $0.agent == .claude }?.totals.estimatedCost ?? 0
    let indexed = report.index?.select(UsageQuery(range: .all), now: now).total.cost ?? 0
    // $4 standard and $8 fast.
    precondition(abs(expected - 12) < 0.001 && abs(indexed - expected) < 0.001, "Index \(indexed), report \(expected)")
    print("Passed the usage index check: fast mode costs match the report.")
}
