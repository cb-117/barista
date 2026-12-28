@testable import BaristaCore
import Foundation

/// MCP registration: adds and removes only Barista's entry, in each agent's format.
func mcpConfigChecks() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("barista-mcp-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    try FileManager.default.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
    let cli = "/Applications/Barista.app/Contents/Helpers/barista"

    // Claude: keeps other servers and keys.
    try Data(#"{"theme":"dark","mcpServers":{"other":{"command":"x"}}}"#.utf8).write(to: home.appendingPathComponent(".claude.json"))
    precondition(MCPConfig.status(.claude, cliPath: cli, home: home) == .missing, "Starts missing")
    try MCPConfig.install(.claude, cliPath: cli, home: home)
    precondition(MCPConfig.status(.claude, cliPath: cli, home: home) == .connected, "Claude connected")
    precondition(MCPConfig.status(.claude, cliPath: "/Old/barista", home: home) == .stale, "Another copy is stale")
    try MCPConfig.uninstall(.claude, home: home)
    let claude = try JSONSerialization.jsonObject(with: Data(contentsOf: home.appendingPathComponent(".claude.json"))) as! [String: Any]
    precondition(claude["theme"] as? String == "dark" && (claude["mcpServers"] as? [String: Any])?["other"] != nil, "Other settings stay")

    // The app's own "Copy MCP setup", pasted by hand: recognized, repaired and removed.
    try Data(#"{"mcpServers":{"barista":{"command":"/Old/barista","args":["mcp"]}}}"#.utf8).write(to: home.appendingPathComponent(".claude.json"))
    precondition(MCPConfig.status(.claude, cliPath: "/Old/barista", home: home) == .connected, "A pasted setup counts")
    try MCPConfig.install(.claude, cliPath: cli, home: home)
    precondition(MCPConfig.status(.claude, cliPath: cli, home: home) == .connected, "A pasted setup can be repaired")
    try MCPConfig.uninstall(.claude, home: home)

    let bad = home.appendingPathComponent(".cursor/mcp.json")
    try FileManager.default.createDirectory(at: bad.deletingLastPathComponent(), withIntermediateDirectories: true)
    let invalid = Data(#"{"mcpServers":[]}"#.utf8)
    try invalid.write(to: bad)
    do {
        try MCPConfig.install(.cursor, cliPath: cli, home: home)
        preconditionFailure("Malformed configuration must fail closed")
    } catch {}
    let untouched = try Data(contentsOf: bad)
    precondition(untouched == invalid)
    try Data(#"{"mcpServers":{"barista":{"command":"test","args":["other"]}}}"#.utf8).write(to: bad)
    precondition(MCPConfig.status(.cursor, cliPath: "test", home: home) == .stale)
    for change in [{ try MCPConfig.install(.cursor, cliPath: cli, home: home) }, { try MCPConfig.uninstall(.cursor, home: home) }] {
        precondition((try? change()) == nil, "Someone else's server named barista is never replaced or removed")
    }
    try Data(#"{"mcpServers":{"barista":{"command":"/Old/barista","args":["mcp"]}}}"#.utf8).write(to: bad)
    try MCPConfig.install(.cursor, cliPath: cli, home: home)
    precondition(MCPConfig.status(.cursor, cliPath: cli, home: home) == .connected, "A moved copy is repaired")
    let backups = try FileManager.default.contentsOfDirectory(atPath: home.path)
    precondition(backups.contains { $0.hasPrefix(".claude.json.bak-") })
    // Codex: a TOML table, other tables untouched, idempotent.
    let toml = home.appendingPathComponent(".codex/config.toml")
    try "model = \"gpt\"\n\n[mcp_servers.other]\ncommand = \"x\"\n".write(to: toml, atomically: true, encoding: .utf8)
    try MCPConfig.install(.codex, cliPath: cli, home: home)
    try MCPConfig.install(.codex, cliPath: cli, home: home)
    let written = try String(contentsOf: toml, encoding: .utf8)
    precondition(written.components(separatedBy: "[mcp_servers.barista]").count == 2, "One Barista table")
    precondition(MCPConfig.status(.codex, cliPath: cli, home: home) == .connected, "Codex connected")
    try MCPConfig.uninstall(.codex, home: home)
    let after = try String(contentsOf: toml, encoding: .utf8)
    precondition(!after.contains("barista") && after.contains("[mcp_servers.other]") && after.contains("model = \"gpt\""), "Codex keeps the rest")

    try written.replacingOccurrences(of: "\n", with: "\r\n").write(to: toml, atomically: true, encoding: .utf8)
    try MCPConfig.install(.codex, cliPath: cli, home: home)
    let windows = try String(contentsOf: toml, encoding: .utf8)
    precondition(windows.components(separatedBy: "[mcp_servers.barista]").count == 2)
    precondition(MCPConfig.status(.codex, cliPath: cli, home: home) == .connected)
    try MCPConfig.uninstall(.codex, home: home)
    let restored = try String(contentsOf: toml, encoding: .utf8)
    precondition(!restored.contains("barista") && restored.contains("[mcp_servers.other]\r\n"))
    for custom in ["mcp_servers = { barista = { command = \"mine\" } }", "[mcp_servers]\nbarista.command = \"mine\"", "[mcp_servers]\nbarista = { command = \"mine\" }",
                   "[mcp_servers.\"barista\"]\ncommand = \"mine\"", "[mcp_servers.barista]\nurl = \"https://example.org\"\n", "[mcp_servers.barista.env]\nKEY = \"1\"",
                   "[mcp_servers.barista]\ncommand = \"\(cli)\"\nargs = [\"mcp\"]\nenabled = false\n"] {
        for path in [cli, nil] {
            precondition((try? MCPConfig.editedTOML(custom, cliPath: path)) == nil, "Custom TOML is left alone: \(custom)")
        }
    }
    // Cursor and Copilot create their files; Grok isn't managed.
    try MCPConfig.install(.cursor, cliPath: cli, home: home)
    try MCPConfig.install(.copilot, cliPath: cli, home: home)
    precondition(MCPConfig.status(.cursor, cliPath: cli, home: home) == .connected && MCPConfig.status(.copilot, cliPath: cli, home: home) == .connected, "Cursor and Copilot")
    try Data("[mcp_servers.barista]\n  command = \"/Old/barista\"\n  args = [\"mcp\"]\n".utf8).write(to: toml)
    precondition(MCPConfig.status(.codex, cliPath: "/Old/barista", home: home) == .connected, "Indentation doesn't matter")
    // A registration someone narrowed is theirs: neither repaired nor removed.
    let copilot = home.appendingPathComponent(".copilot/mcp-config.json")
    let narrowed = Data(#"{"mcpServers":{"barista":{"args":["mcp"],"command":"/Old/barista","tools":["barista_status"],"type":"local"}}}"#.utf8)
    try narrowed.write(to: copilot)
    precondition((try? MCPConfig.install(.copilot, cliPath: cli, home: home)) == nil && (try? MCPConfig.uninstall(.copilot, home: home)) == nil, "Customized Copilot tools are kept")
    precondition((try? Data(contentsOf: copilot)) == narrowed, "The file is unchanged")
    precondition(MCPConfig.status(.copilot, cliPath: "/Old/barista", home: home) == .stale, "Customized tools need a look, as on Windows and Linux")
    precondition(MCPConfig.status(.grok, cliPath: cli, home: home) == .unsupported, "Grok not managed")
    print("Passed the MCP registration check: Claude Code, Codex, Cursor, and Copilot.")
}
