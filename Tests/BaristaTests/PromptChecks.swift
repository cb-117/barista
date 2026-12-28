@testable import BaristaCore
import Foundation

/// Prompts come from Claude Code's and Codex's logs: yours only, newest first, nothing the agent wrote itself.
func promptChecks() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("barista-prompts-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let claude = home.appendingPathComponent(".claude/projects/-tmp-alpha")
    let codex = home.appendingPathComponent(".codex/sessions/2026/12/12")
    try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
    let claudeLines = [
        #"{"type":"user","uuid":"u6","timestamp":"2026-12-12T09:00:00.000Z","cwd":"/tmp/alpha","message":{"role":"user","content":[{"type":"image","source":{}},{"type":"text","text":"match this mockup"}]}}"#,
        #"{"type":"user","uuid":"u1","timestamp":"2026-12-12T10:00:00.000Z","cwd":"/tmp/alpha","message":{"role":"user","content":"fix the build"}}"#,
        #"{"type":"user","uuid":"u2","timestamp":"2026-12-12T10:01:00.000Z","message":{"role":"user","content":[{"type":"tool_result","content":"ok"}]}}"#,
        #"{"type":"user","uuid":"u5","timestamp":"2026-12-12T10:01:30.000Z","cwd":"/tmp/alpha","message":{"role":"user","content":[{"type":"tool_result","content":"ok"},{"type":"text","text":"reminder"}]}}"#,
        #"{"type":"user","uuid":"u3","isMeta":true,"timestamp":"2026-12-12T10:02:00.000Z","message":{"role":"user","content":"meta"}}"#,
        #"{"type":"user","uuid":"u4","timestamp":"2026-12-12T10:03:00.000Z","message":{"role":"user","content":"<command-name>/clear</command-name>"}}"#,
    ]
    try Data(claudeLines.joined(separator: "\n").utf8).write(to: claude.appendingPathComponent("s1.jsonl"))
    let codexLines = [
        #"{"type":"turn_context","timestamp":"2026-12-12T11:00:00.000Z","payload":{"cwd":"/tmp/beta"}}"#,
        #"{"type":"response_item","timestamp":"2026-12-12T11:00:01.000Z","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>x</environment_context>"}]}}"#,
        #"{"type":"response_item","timestamp":"2026-12-12T11:00:02.000Z","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"add tests"}]}}"#,
        #"{"type":"response_item","timestamp":"2026-12-12T11:00:03.000Z","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"done"}]}}"#,
    ]
    try Data(codexLines.joined(separator: "\n").utf8).write(to: codex.appendingPathComponent("rollout.jsonl"))
    let now = ISO8601DateFormatter().date(from: "2026-12-13T00:00:00Z")!
    let prompts = PromptLog.recent(days: 30, home: home, savedFolder: home, now: now)
    precondition(prompts.map(\.text) == ["add tests", "fix the build", "match this mockup"], "Only your prompts, newest first: \(prompts.map(\.text))")
    precondition(prompts[0].agent == "codex" && prompts[0].project == "beta", "Codex prompt with its folder")
    precondition(prompts[1].agent == "claude" && prompts[1].project == "alpha", "Claude prompt with its folder")
    precondition(PromptLog.recent(days: 1, home: home, savedFolder: home, now: now.addingTimeInterval(86400 * 5)).isEmpty, "Older prompts are left out")
    // Codex moves a conversation's log when you archive it.
    let archive = home.appendingPathComponent(".codex/archived_sessions")
    try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: codex.appendingPathComponent("rollout.jsonl"), to: archive.appendingPathComponent("rollout.jsonl"))
    precondition(PromptLog.recent(days: 30, home: home, savedFolder: home, now: now).map(\.text) == prompts.map(\.text), "Archived conversations keep their prompts")
    for agent in HookAgent.allCases { precondition(!PromptLog.enabled(agent, folder: home), "Saving is off until you turn it on") }
    PromptLog.save(agent: .grok, text: "not saved", project: nil, folder: home, now: now)
    precondition(!FileManager.default.fileExists(atPath: home.appendingPathComponent("prompts.jsonl").path))
    for agent in HookAgent.allCases { try PromptLog.configure(agent, enabled: true, folder: home) }
    PromptLog.save(agent: .grok, text: "plan the release", project: "gamma", folder: home, now: now.addingTimeInterval(-60))
    let withSaved = PromptLog.recent(days: 30, home: home, savedFolder: home, now: now)
    precondition(withSaved.first?.agent == "grok" && withSaved.first?.project == "gamma", "Saved hook prompts join the list")
    let mode = (try? FileManager.default.attributesOfItem(atPath: home.appendingPathComponent("prompts.jsonl").path)[.posixPermissions] as? Int) ?? 0
    precondition(mode == 0o600, "Only you can read saved prompts")
    DispatchQueue.concurrentPerform(iterations: 32) { n in
        PromptLog.save(agent: .cursor, text: "Prompt \(n)", project: nil, folder: home, now: now)
    }
    let captured = PromptLog.recent(home: home, savedFolder: home, now: now).filter { $0.agent == "cursor" }
    precondition(Set(captured.map(\.text)).count == 32, "Concurrent prompt capture keeps complete records")
    precondition(PromptLog.clearSaved(folder: home))
    let unrelated = home.appendingPathComponent("other")
    try Data("unchanged".utf8).write(to: unrelated)
    try FileManager.default.createSymbolicLink(at: home.appendingPathComponent("prompts.jsonl"), withDestinationURL: unrelated)
    PromptLog.save(agent: .cursor, text: "sample", project: nil, folder: home)
    let retained = try Data(contentsOf: unrelated)
    precondition(retained == Data("unchanged".utf8))
    precondition(PromptLog.clearSaved(folder: home))
    precondition(PromptLog.recent(days: 30, home: home, savedFolder: home, now: now).count == 3, "Clearing removes saved prompts only")
    for agent in HookAgent.allCases {
        precondition(PromptLog.enabled(agent, folder: home))
        try PromptLog.configure(agent, enabled: false, folder: home)
        PromptLog.save(agent: agent, text: "not retained", project: nil, folder: home, now: now)
        precondition(!FileManager.default.fileExists(atPath: home.appendingPathComponent("prompts.jsonl").path))
        try PromptLog.configure(agent, enabled: true, folder: home)
    }
    for i in 0..<243 {
        PromptLog.save(agent: .copilot, text: "Page \(i)", project: nil, folder: home, now: now.addingTimeInterval(Double(i) - 243))
    }
    var feed = PromptFeed(agent: "copilot", home: home, savedFolder: home, now: now)
    let first = feed.next()
    precondition(first.count == 100 && first.first?.text == "Page 242" && feed.decodedCount <= 101)
    PromptLog.save(agent: .copilot, text: "new", project: nil, folder: home, now: now)
    let second = feed.next(), third = feed.next()
    precondition(second.count == 100 && third.count == 43 && third.last?.text == "Page 0")
    precondition(Set((first + second + third).map(\.id)).count == 243 && !feed.hasMore)
    var filtered = PromptFeed(search: "page 20", home: home, savedFolder: home, now: now)
    precondition(filtered.next().count == 11)
    print("Passed the prompt check: your prompts only, newest first, with folders.")
}
