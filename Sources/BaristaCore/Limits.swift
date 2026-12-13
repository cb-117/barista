import Foundation

/// Plan limits for each agent's subscription, as the agents themselves report them.
/// docs/USAGE.md ("Plan limits") is the specification; the Rust build implements the same rules.
public struct LimitWindow: Sendable, Equatable {
    public let id: String
    public let label: String
    public let windowMinutes: Int?
    public let usedPercent: Double
    public let resetsAt: Date?
    /// The window's reset time has passed since it was observed, so nothing is used yet.
    public let reset: Bool
    public var usedUSD: Double?
    public var limitUSD: Double?
    public var period: String?
    /// Pace (docs/USAGE.md, "Pace"); each nil when unknown.
    /// How much of the window has passed: where even use would put the bar.
    public var elapsedPercent: Double?
    /// The percentage at the reset if the rate so far holds.
    public var projectedPercent: Double?
    /// When the window runs out at this rate, if that is before it resets.
    public var limitAt: Date?
    /// "over" when on course to run out before the reset, else "ok".
    public var pace: String?

    /// Fills in the pace fields from the time the window has left.
    mutating func applyPace(now: Date) {
        guard let minutes = windowMinutes, minutes > 0, let resetsAt, !reset else { return }
        let span = Double(minutes) * 60
        let elapsed = span - resetsAt.timeIntervalSince(now)
        guard elapsed > 0 else { return }
        let fraction = min(elapsed / span, 1)
        let round1 = { (value: Double) in (value * 10).rounded() / 10 }
        elapsedPercent = round1(fraction * 100)
        // Early in a window one burst projects nonsense.
        guard fraction >= 0.08, usedPercent >= 1 else { return }
        let projected = usedPercent / fraction
        projectedPercent = round1(projected)
        pace = projected >= 100 ? "over" : "ok"
        if usedPercent < 100 {
            let hit = now.addingTimeInterval((100 - usedPercent) * (fraction * span) / usedPercent)
            if hit < resetsAt { limitAt = hit }
        }
    }
}

public struct PlanCredits: Sendable, Equatable {
    public let balance: String?
    public let unlimited: Bool
}

public struct PlanLimits: Sendable, Equatable {
    public let agent: UsageAgent
    public let name: String
    public let source: String?
    public let observedAt: Date?
    public var plan: String?
    public let credits: PlanCredits?
    public let windows: [LimitWindow]
    public var available: Bool { observedAt != nil }

    /// "5-hour", "Weekly", "N-hour" (whole hours under a day), or "N-day".
    public static func label(minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return "Limit" }
        switch minutes {
        case 300: return "5-hour"
        case 10080: return "Weekly"
        case ..<1440: return "\(max(1, Int((Double(minutes) / 60).rounded())))-hour"
        default: return "\(max(1, Int((Double(minutes) / 1440).rounded())))-day"
        }
    }

    /// A window whose reset time has passed reports 0% used.
    public static func window(id: String, minutes: Int?, usedPercent: Double, resetsAt: Date?, now: Date, label: String? = nil) -> LimitWindow {
        let reset = resetsAt.map { $0 <= now } ?? false
        var window = LimitWindow(id: id, label: label ?? Self.label(minutes: minutes), windowMinutes: minutes,
                                 usedPercent: reset ? 0 : usedPercent, resetsAt: resetsAt, reset: reset)
        window.applyPace(now: now)
        return window
    }

    static func unavailable(_ agent: UsageAgent, name: String) -> PlanLimits {
        PlanLimits(agent: agent, name: name, source: nil, observedAt: nil, plan: nil, credits: nil, windows: [])
    }
}

/// The latest Codex `rate_limits`, kept per log file in the usage cache.
struct CodexLimitState: Codable, Equatable {
    struct Window: Codable, Equatable {
        var usedPercent: Double
        var windowMinutes: Int?
        var resetsAt: Double?
    }
    var observedAt: Double
    var primary: Window?
    var secondary: Window?
    var plan: String?
    var balance: String?
    var unlimited: Bool?

    /// Parses a token_count event's `rate_limits`; nil unless it has a primary or secondary window.
    init?(_ value: Any?, at time: Date) {
        guard let limits = value as? [String: Any] else { return nil }
        func window(_ key: String) -> Window? {
            guard let raw = limits[key] as? [String: Any], let used = raw["used_percent"] as? NSNumber else { return nil }
            return Window(usedPercent: used.doubleValue, windowMinutes: (raw["window_minutes"] as? NSNumber)?.intValue,
                          resetsAt: (raw["resets_at"] as? NSNumber)?.doubleValue)
        }
        primary = window("primary")
        secondary = window("secondary")
        guard primary != nil || secondary != nil else { return nil }
        observedAt = time.timeIntervalSince1970
        plan = limits["plan_type"] as? String
        if let credits = limits["credits"] as? [String: Any] {
            balance = credits["balance"] as? String
            unlimited = credits["unlimited"] as? Bool ?? false
        }
    }

    func limits(now: Date) -> PlanLimits {
        let windows = [("primary", primary), ("secondary", secondary)].compactMap { id, raw in
            raw.map { PlanLimits.window(id: id, minutes: $0.windowMinutes, usedPercent: $0.usedPercent,
                                        resetsAt: $0.resetsAt.map(Date.init(timeIntervalSince1970:)), now: now) }
        }
        let credits = unlimited.map { PlanCredits(balance: balance, unlimited: $0) }
        return PlanLimits(agent: .codex, name: "ChatGPT plan", source: "Codex", observedAt: Date(timeIntervalSince1970: observedAt),
                          plan: plan, credits: credits, windows: windows)
    }
}

public enum ClaudeLimits {
    /// Written by `barista statusline` from Claude Code's `rate_limits`.
    static var statusLineFile: URL { UsageLocations.dataDirectory.appendingPathComponent("claude-limits.json") }
    /// The Claude desktop app's own snapshots (undocumented; ignored when unreadable).
    static var appFile: URL {
        if let override = ProcessInfo.processInfo.environment["BARISTA_CLAUDE_APP_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override).appendingPathComponent("plan-usage-history.json")
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/plan-usage-history.json")
    }

    /// Saves Claude Code's `rate_limits` (when it sent them) for the Usage & Limits view.
    public static func record(_ rateLimits: [String: Any], now: Date = Date()) {
        let object: [String: Any] = ["observedAt": UsageStore.formatDate(now), "rateLimits": rateLimits]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: UsageLocations.dataDirectory, withIntermediateDirectories: true)
        try? data.write(to: statusLineFile, options: .atomic)
    }

    public static func current(now: Date) -> PlanLimits {
        let candidates = [fromStatusLine(now: now), fromApp(now: now)].compactMap { $0 }
        guard var newest = candidates.max(by: { ($0.observedAt ?? .distantPast) < ($1.observedAt ?? .distantPast) }) else {
            return .unavailable(.claude, name: "Claude plan")
        }
        newest.plan = ClaudeProfile.planName()
        return newest
    }

    private static func fromStatusLine(now: Date) -> PlanLimits? {
        guard let data = try? Data(contentsOf: statusLineFile),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let observed = (object["observedAt"] as? String).flatMap(UsageStore.parseDate),
              let limits = object["rateLimits"] as? [String: Any] else { return nil }
        var windows: [LimitWindow] = []
        for (id, minutes) in [("five_hour", 300), ("seven_day", 10080)] {
            guard let raw = limits[id] as? [String: Any], let used = raw["used_percentage"] as? NSNumber else { continue }
            windows.append(PlanLimits.window(id: id, minutes: minutes, usedPercent: used.doubleValue,
                                             resetsAt: (raw["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }, now: now))
        }
        if let raw = limits["spend_limit"] as? [String: Any], let used = raw["used_percentage"] as? NSNumber {
            var spend = PlanLimits.window(id: "spend_limit", minutes: nil, usedPercent: used.doubleValue,
                                          resetsAt: (raw["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) },
                                          now: now, label: "Spend limit")
            spend.usedUSD = (raw["used_usd"] as? NSNumber)?.doubleValue
            spend.limitUSD = (raw["limit_usd"] as? NSNumber)?.doubleValue
            spend.period = raw["period"] as? String
            windows.append(spend)
        }
        return PlanLimits(agent: .claude, name: "Claude plan", source: "Claude Code", observedAt: observed, plan: nil, credits: nil, windows: windows)
    }

    private static func fromApp(now: Date) -> PlanLimits? {
        guard let data = try? Data(contentsOf: appFile),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let samples = object["samples"] as? [[String: Any]] else { return nil }
        let latest = samples.compactMap { sample -> (Double, [String: Any])? in
            guard let t = (sample["t"] as? NSNumber)?.doubleValue, let u = sample["u"] as? [String: Any] else { return nil }
            return (t, u)
        }.max { $0.0 < $1.0 }
        // The app writes this file rarely; an old snapshot is likely from a past window, so it's ignored.
        guard let (t, usage) = latest, now.timeIntervalSince1970 - t / 1000 <= 3600 else { return nil }
        let windows = [("five_hour", "fh", 300), ("seven_day", "sd", 10080)].compactMap { id, key, minutes -> LimitWindow? in
            (usage[key] as? NSNumber).map { PlanLimits.window(id: id, minutes: minutes, usedPercent: $0.doubleValue, resetsAt: nil, now: now) }
        }
        guard !windows.isEmpty else { return nil }
        return PlanLimits(agent: .claude, name: "Claude plan", source: "Claude app",
                          observedAt: Date(timeIntervalSince1970: t / 1000), plan: nil, credits: nil, windows: windows)
    }
}

/// The Claude plan's name, from the profile Claude Code keeps on this computer. No network request.
enum ClaudeProfile {
    static var file: URL {
        if let configured = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !configured.isEmpty,
           let first = configured.split(separator: ",").first {
            return URL(fileURLWithPath: String(first).trimmingCharacters(in: .whitespaces)).appendingPathComponent(".claude.json")
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
    }

    static func planName() -> String? {
        guard let data = try? Data(contentsOf: file),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let account = object["oauthAccount"] as? [String: Any] else { return nil }
        let text = { (key: String) -> String? in (account[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        return planName(type: text("organizationType") ?? "", tier: text("userRateLimitTier") ?? text("organizationRateLimitTier") ?? "")
    }

    /// "Max 5x", "Team", "Pro"…, or nil when the profile doesn't say.
    static func planName(type: String, tier: String) -> String? {
        if type.contains("enterprise") { return "Enterprise" }
        if type.contains("team") { return "Team" }
        if tier.contains("max_20x") { return "Max 20x" }
        if tier.contains("max_5x") { return "Max 5x" }
        if tier.contains("max") || type.contains("max") { return "Max" }
        if tier.contains("pro") || type.contains("pro") { return "Pro" }
        return nil
    }
}

/// Codex owns the browser login and credentials. Only approved limits are saved by Barista.
public enum CodexAccount {
    static var resultFile: URL { UsageLocations.dataDirectory.appendingPathComponent("codex-account-limits.json") }
    static let maxAge: TimeInterval = 3600
    public enum Action: Sendable { case login, refresh, logout }
    public enum Outcome: Sendable {
        case updated, signedOut, missing, failed, connected
        public var ok: Bool { self == .updated || self == .signedOut }
        public var message: String {
            switch self {
            case .connected: "Signed in. Limits are unavailable. Try refreshing later."
            case .updated: "ChatGPT account limits updated."
            case .signedOut: "Signed out of Barista’s ChatGPT connection."
            case .missing: "Install the Codex CLI to connect ChatGPT."
            case .failed: "ChatGPT could not connect. Check your Codex installation and sign-in."
            }
        }
    }

    static func openServer(binary: URL, follow: Bool, timeout: Double) throws -> ProviderSession {
        let profile = UsageLocations.dataDirectory.appendingPathComponent("codex-profile")
        let args = follow ? ["app-server"] : ["app-server", "-c", "cli_auth_credentials_store=\"keyring\""]
        let server = try ProviderSession(executable: binary, arguments: args, home: follow ? nil : profile, timeout: timeout)
        do {
            try server.send(["id": 1, "method": "initialize", "params": ["clientInfo": ["name": "barista", "title": "Barista", "version": BaristaVersion.current]]])
            _ = try server.reply(id: 1)
            try server.send(["method": "initialized"])
            return server
        } catch {
            server.close()
            throw error
        }
    }

    public static func refresh(action: Action = .refresh, follow: Bool = false, followingExisting: Bool = false,
                               openBrowser: (@Sendable (URL) -> Void)? = nil) -> Outcome {
        guard let binary = ProviderSession.executable("codex") else { return .missing }
        guard !follow || action == .refresh else { return .failed }
        var connected = false
        do {
            let server = try openServer(binary: binary, follow: follow, timeout: action == .login ? 180 : 15)
            defer { server.close() }
            switch action {
            case .login:
                try server.send(["id": 2, "method": "account/login/start", "params": ["type": "chatgpt"]])
                let response = try server.reply(id: 2)
                guard let id = response["loginId"] as? String, let value = response["authUrl"] as? String,
                      let url = URL(string: value), url.scheme == "https", url.user == nil,
                      ["auth.openai.com", "chatgpt.com", "auth0.openai.com"].contains(url.host ?? ""),
                      let openBrowser else { return .failed }
                openBrowser(url)
                while true {
                    guard let rpc = try JSONSerialization.jsonObject(with: server.line()) as? [String: Any],
                          rpc["method"] as? String == "account/login/completed",
                          let params = rpc["params"] as? [String: Any], params["loginId"] as? String == id else { continue }
                    guard params["success"] as? Bool == true else { return .failed }
                    connected = true
                    try FileManager.default.createDirectory(at: UsageLocations.dataDirectory, withIntermediateDirectories: true)
                    try Data(#"{"follow":false}"#.utf8).write(to: resultFile, options: .atomic)
                    break
                }
            case .logout:
                try server.send(["id": 2, "method": "account/logout"])
                _ = try server.reply(id: 2)
                if !followingExisting { forget() }
                return .signedOut
            case .refresh: break
            }
            try server.send(["id": 3, "method": "account/rateLimits/read"])
            guard let limits = try server.reply(id: 3)["rateLimits"] as? [String: Any] else { return connected ? .connected : .failed }
            var windows: [String: Any] = [:]
            for key in ["primary", "secondary"] {
                guard let raw = limits[key] as? [String: Any], let used = raw["usedPercent"] as? Double,
                      (0...100).contains(used) else { continue }
                var window: [String: Any] = ["used_percent": used]
                if let minutes = raw["windowDurationMins"] as? Int, (1...525600).contains(minutes) {
                    window["limit_window_seconds"] = minutes * 60
                }
                if let reset = raw["resetsAt"] as? Int { window["reset_at"] = reset }
                windows[key + "_window"] = window
            }
            var usage: [String: Any] = ["rate_limit": windows]
            if let plan = limits["planType"] as? String { usage["plan_type"] = plan }
            if let credits = limits["credits"] as? [String: Any] {
                usage["credits"] = ["balance": credits["balance"] as? String ?? "", "unlimited": credits["unlimited"] as? Bool ?? false]
            }
            guard !windows.isEmpty || usage["credits"] != nil else { return connected ? .connected : .failed }
            let object: [String: Any] = ["observedAt": UsageStore.formatDate(Date()), "usage": usage, "follow": follow]
            try FileManager.default.createDirectory(at: UsageLocations.dataDirectory, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: object).write(to: resultFile, options: .atomic)
            return .updated
        } catch { return connected ? .connected : .failed }
    }

    /// Turning the setting off: forget the saved result.
    public static func forget() {
        try? FileManager.default.removeItem(at: resultFile)
    }

    /// A separate profile never borrows windows from the user's ordinary Codex sessions.
    static func selected(now: Date, logged: PlanLimits?) -> PlanLimits? {
        guard let data = try? Data(contentsOf: resultFile) else { return logged }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let saved = current(now: now)
        guard object["follow"] as? Bool == true else { return saved }
        return [saved, logged].compactMap { $0 }
            .max { ($0.observedAt ?? .distantPast) < ($1.observedAt ?? .distantPast) }
    }

    static func current(now: Date) -> PlanLimits? {
        guard let data = try? Data(contentsOf: resultFile),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let observed = (object["observedAt"] as? String).flatMap(UsageStore.parseDate),
              let usage = object["usage"] as? [String: Any],
              now.timeIntervalSince(observed) <= maxAge else { return nil }
        let rateLimit = usage["rate_limit"] as? [String: Any]
        var windows: [LimitWindow] = []
        for (id, key) in [("primary", "primary_window"), ("secondary", "secondary_window")] {
            guard let raw = rateLimit?[key] as? [String: Any], let used = (raw["used_percent"] as? NSNumber)?.doubleValue else { continue }
            let seconds = (raw["limit_window_seconds"] as? NSNumber)?.doubleValue ?? 0
            let minutes = Int((seconds / 60).rounded())
            windows.append(PlanLimits.window(id: id, minutes: minutes > 0 ? minutes : nil, usedPercent: used,
                                             resetsAt: (raw["reset_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }, now: now))
        }
        var credits: PlanCredits?
        if let raw = usage["credits"] as? [String: Any] {
            credits = PlanCredits(balance: raw["balance"] as? String, unlimited: raw["unlimited"] as? Bool ?? false)
        }
        return PlanLimits(agent: .codex, name: "ChatGPT plan", source: "ChatGPT account", observedAt: observed,
                          plan: usage["plan_type"] as? String, credits: credits, windows: windows)
    }
}
