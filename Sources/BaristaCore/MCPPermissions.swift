import Foundation

/// Shared by the app and the stdio helper. A damaged policy never grants access.
public struct MCPPermissions: Codable, Equatable, Sendable {
    public var system = true
    public var usage = true
    public var prompts = false
    public var sessionControl = true
    public init() {}

    private static var url: URL { UsageLocations.dataDirectory.appendingPathComponent("mcp-permissions.json") }

    public static func load() -> Self {
        do { return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url)) }
        catch CocoaError.fileReadNoSuchFile { return Self() }
        catch {
            var denied = Self()
            denied.system = false
            denied.usage = false
            denied.sessionControl = false
            return denied
        }
    }

    public func save() throws {
        try FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: Self.url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.url.path)
    }
}
