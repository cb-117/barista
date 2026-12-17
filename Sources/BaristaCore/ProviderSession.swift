import Foundation
import Darwin

/// Run only the installed provider binary or our bundled helper. Keep stdout in memory.
public final class ProviderSession {
    private let child = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var pending = Data()
    private let deadline: TimeInterval
    private static let failed = CoffeeError.message("The provider did not respond. Check its installation and sign-in.")

    public static func executable(_ name: String) -> URL? {
        let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for folder in paths + [home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/Applications/Codex.app/Contents/Resources"] where folder.hasPrefix("/") {
            let file = URL(fileURLWithPath: folder).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: file.path) { return file }
        }
        return nil
    }

    public init(executable: URL, arguments: [String], home: URL? = nil, timeout: Double = 8) throws {
        deadline = ProcessInfo.processInfo.systemUptime + timeout
        child.executableURL = executable
        child.arguments = arguments
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        child.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        if let home {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var env = child.environment ?? ProcessInfo.processInfo.environment
            env["CODEX_HOME"] = home.path
            for name in ["OPENAI_API_KEY", "CODEX_API_KEY", "CODEX_ACCESS_TOKEN"] { env.removeValue(forKey: name) }
            child.environment = env
            child.currentDirectoryURL = home
        }
        try child.run()
    }

    public func close() {
        try? input.fileHandleForWriting.close()
        if child.isRunning { child.terminate() }
        try? output.fileHandleForReading.close()
    }

    public func send(_ object: [String: Any]) throws {
        guard child.isRunning else { throw Self.failed }
        try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: object) + Data([10]))
    }

    public func line() throws -> Data {
        let fd = output.fileHandleForReading.fileDescriptor
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        while pending.count < 1_048_576 && !Task.isCancelled {
            if let end = pending.firstIndex(of: 10) {
                let line = Data(pending[..<end])
                pending.removeSubrange(...end)
                return line
            }
            let seconds = deadline - ProcessInfo.processInfo.systemUptime
            guard seconds > 0 else { break }
            let result = poll(&descriptor, 1, Int32(min(250, seconds * 1000)))
            if result == 0 || (result < 0 && errno == EINTR) { continue }
            guard result > 0 else { break }
            var buffer = [UInt8](repeating: 0, count: 8192)
            let count = Darwin.read(fd, &buffer, buffer.count)
            guard count > 0 else { break }
            pending.append(contentsOf: buffer.prefix(count))
        }
        if !pending.isEmpty && !child.isRunning {
            defer { pending.removeAll() }
            return pending
        }
        throw Self.failed
    }

    public func reply(id: Int) throws -> [String: Any] {
        while true {
            guard let message = try JSONSerialization.jsonObject(with: line()) as? [String: Any] else { throw Self.failed }
            guard message["id"] as? Int == id else { continue }
            guard let result = message["result"] as? [String: Any] else { throw Self.failed }
            return result
        }
    }

    public static func testMCP(cli: URL) throws {
        let rpc = try ProviderSession(executable: cli, arguments: ["mcp", "--no-launch"])
        defer { rpc.close() }
        try rpc.send(["jsonrpc":"2.0", "id":1, "method":"initialize", "params":[
            "protocolVersion":"2025-11-25", "clientInfo":["name":"Barista","version":BaristaVersion.current], "capabilities":[:]]])
        guard try rpc.reply(id: 1)["capabilities"] != nil else { throw failed }
        try rpc.send(["jsonrpc":"2.0", "method":"notifications/initialized"])
        try rpc.send(["jsonrpc":"2.0", "id":2, "method":"tools/list"])
        guard let tools = try rpc.reply(id: 2)["tools"] as? [[String: Any]], !tools.isEmpty else { throw failed }
    }
}
