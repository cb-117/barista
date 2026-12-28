@testable import BaristaCore
import Foundation

/// GitHub Copilot CLI and Grok Build hooks: file shape, one command per Copilot event, repair, and removal.
func newAgentHookChecks() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("barista-hooks-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let cli = "/Applications/Barista.app/Contents/Helpers/barista"

    // Copilot: {"version": 1, "hooks": {event: [{"type": "command", "bash": "... --event <event>", "timeoutSec"}]}}
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("copilot"), withIntermediateDirectories: true)
    let copilot = folder.appendingPathComponent("copilot/barista.json")
    try AgentHooks.install(cliPath: cli, agent: .copilot, settings: copilot)
    let root = try JSONSerialization.jsonObject(with: Data(contentsOf: copilot)) as! [String: Any]
    precondition(root["version"] as? Int == 1, "Copilot needs version 1")
    let hooks = root["hooks"] as! [String: Any]
    precondition(Set(hooks.keys) == Set(HookAgent.copilot.events), "Every Copilot event")
    let start = (hooks["userPromptSubmitted"] as! [[String: Any]])[0]
    precondition(start["bash"] as? String == "'\(cli)' hook --agent copilot --event userPromptSubmitted", "Copilot command names its event")
    precondition(start["timeoutSec"] as? Int == 10, "Copilot timeout in seconds")
    precondition(AgentHooks.isFullyInstalled(cliPath: cli, agent: .copilot, settings: copilot), "Copilot connected")
    precondition(!AgentHooks.isFullyInstalled(cliPath: "/Other/barista", agent: .copilot, settings: copilot), "Another copy needs repair")
    precondition(AgentHooks.isOurs("'\(cli)' hook --agent copilot --event agentStop"), "Recognizes its Copilot commands")
    precondition(!AgentHooks.isOurs("'\(cli)' hook --agent copilot --event rm -rf"), "Only a single-word event")
    try AgentHooks.uninstall(agent: .copilot, settings: copilot)
    precondition(!FileManager.default.fileExists(atPath: copilot.path), "Removes a file that only held Barista's hooks")

    // After the app moves, only the missing path changes; whatever someone edited stays.
    let claude = folder.appendingPathComponent("settings.json")
    let here = folder.appendingPathComponent("It's here/barista").path, gone = folder.appendingPathComponent("It's gone/barista").path
    try FileManager.default.createDirectory(atPath: (here as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try Data().write(to: URL(fileURLWithPath: here))
    try AgentHooks.install(cliPath: here, agent: .claude, settings: claude)
    let untouched = try Data(contentsOf: claude)
    try AgentHooks.repairMoved(cliPath: cli, agent: .claude, settings: claude)
    precondition((try? Data(contentsOf: claude)) == untouched, "A copy that still exists is left alone")
    func edited(_ path: String) -> NSDictionary {
        let command = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "' "
        return ["model": "sonnet", "statusLine": ["type": "command", "command": command + "statusline --chain 0123456789abcdef", "padding": 2],
                "hooks": ["PreToolUse": [["matcher": "Bash", "hooks": [["type": "command", "command": command + "hook", "timeout": 2, "async": true],
                                                                       ["type": "command", "command": "say hook"]]]],
                          "SessionStart": [["hooks": [["type": "command", "command": command + "hook"]]]]]]
    }
    try JSONSerialization.data(withJSONObject: edited(gone)).write(to: claude)
    try AgentHooks.repairMoved(cliPath: here, agent: .claude, settings: claude)
    let repaired = try JSONSerialization.jsonObject(with: Data(contentsOf: claude)) as! NSDictionary
    precondition(repaired == edited(here), "Only the path changes")
    try AgentHooks.install(cliPath: gone, agent: .copilot, settings: copilot)
    try AgentHooks.repairMoved(cliPath: here, agent: .copilot, settings: copilot)
    precondition(AgentHooks.isFullyInstalled(cliPath: here, agent: .copilot, settings: copilot), "Copilot's per-event commands move too")
    try AgentHooks.uninstall(agent: .copilot, settings: copilot)

    // Grok: Claude's shape, with its three ways a turn ends, and someone else's hook left alone.
    let grok = folder.appendingPathComponent("barista.json")
    let other = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#
    try Data(other.utf8).write(to: grok)
    try AgentHooks.install(cliPath: cli, agent: .grok, settings: grok)
    precondition(AgentHooks.isFullyInstalled(cliPath: cli, agent: .grok, settings: grok), "Grok connected")
    let grokHooks = (try JSONSerialization.jsonObject(with: Data(contentsOf: grok)) as! [String: Any])["hooks"] as! [String: Any]
    precondition(grokHooks["StopCancelled"] != nil && grokHooks["StopFailure"] != nil, "Every way a Grok turn ends")
    precondition((grokHooks["PreToolUse"] as! [[String: Any]])[0]["matcher"] as? String == "*", "Tool hooks match every tool")
    precondition((grokHooks["Stop"] as! [[String: Any]]).count == 2, "Keeps the user's own Stop hook")
    try AgentHooks.uninstall(agent: .grok, settings: grok)
    let left = (try JSONSerialization.jsonObject(with: Data(contentsOf: grok)) as! [String: Any])["hooks"] as! [String: Any]
    precondition(Array(left.keys) == ["Stop"], "Only the user's hook remains")
    print("Passed the Copilot and Grok hook check: file shape, events, repair, and removal.")
}
