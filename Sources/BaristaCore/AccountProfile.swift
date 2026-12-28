import CryptoKit
import Foundation

/// Local UI only. Account details are deliberately absent from UsageReport and control replies.
public enum ProfileStatus: Equatable, Sendable {
    case signedIn(String), signedOut, unavailable, noIdentity

    static func claude(_ reply: [String: Any]) -> Self {
        guard let active = reply["loggedIn"] as? Bool else { return .unavailable }
        return active ? identity(reply["email"]) : .signedOut
    }

    static func codex(_ reply: [String: Any]) -> Self {
        if reply["account"] is NSNull { return .signedOut }
        guard let account = reply["account"] as? [String: Any] else { return .unavailable }
        guard account["type"] as? String == "chatgpt" else { return .noIdentity }
        return identity(account["email"])
    }

    private static func identity(_ value: Any?) -> Self {
        guard let email = value as? String, email.utf8.count <= 254,
              email.split(separator: "@", omittingEmptySubsequences: false).count == 2,
              !email.hasPrefix("@"), !email.hasSuffix("@"),
              !email.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0) })
        else { return .noIdentity }
        return .signedIn(email)
    }
}

public enum AccountProfile: String, Sendable, CaseIterable {
    case claude, codex, claudeApp, chatGPTApp, copilot, grok

    public var title: String {
        switch self {
        case .claude: "Claude Code CLI"
        case .codex: "Codex CLI"
        case .claudeApp: "Claude app"
        case .chatGPTApp: "ChatGPT app"
        case .copilot: "Copilot CLI"
        case .grok: "Grok Build CLI"
        }
    }

    public var reportsIdentity: Bool { self == .claude || self == .codex }

    public func shouldInspect(hovered: Bool, selected: Bool, privateMode: Bool) -> Bool {
        reportsIdentity && !privateMode && (hovered || selected)
    }

    public static func nickname(_ text: String) -> String {
        let clean = text.components(separatedBy: .whitespacesAndNewlines.union(.controlCharacters))
            .filter { !$0.isEmpty }.joined(separator: " ")
        return String(clean.prefix(40))
    }

    public func nicknameKey(for status: ProfileStatus) -> String {
        let prefix = "profileNickname." + rawValue
        guard case .signedIn(let address) = status else { return prefix }
        let hash = SHA256.hash(data: Data(address.lowercased().utf8))
        return prefix + "." + hash.map { String(format: "%02x", $0) }.joined()
    }

    /// Query only provider-reported status, never credentials or transcript metadata.
    public func inspect() -> ProfileStatus {
        do {
            switch self {
            case .claude:
                guard let binary = ProviderSession.executable("claude") else { return .unavailable }
                let cli = try ProviderSession(executable: binary, arguments: ["auth", "status", "--json"], timeout: 5)
                defer { cli.close() }
                var output = Data()
                while output.count < 65_536 {
                    let line = try cli.line()
                    guard line.count <= 65_536 - output.count else { return .unavailable }
                    output.append(line)
                    if let object = try? JSONSerialization.jsonObject(with: output) as? [String: Any] {
                        return .claude(object)
                    }
                }
                return .unavailable
            case .codex:
                guard let binary = ProviderSession.executable("codex") else { return .unavailable }
                let server = try ProviderSession(executable: binary, arguments: ["app-server"], timeout: 6)
                defer { server.close() }
                try server.send(["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "barista", "title": "Barista", "version": BaristaVersion.current]]])
                _ = try server.reply(id: 1)
                try server.send(["method": "initialized"])
                try server.send(["id": 2, "method": "account/read", "params": ["refreshToken": false]])
                return .codex(try server.reply(id: 2))
            default: return .unavailable
            }
        } catch { return .unavailable }
    }
}
