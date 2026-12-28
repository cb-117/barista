import Foundation

/// A barista:// link from a widget, control, notification, Shortcut, or script.
/// Parsing lives here so the rules are checked; the app decides what each one does.
public enum BaristaLink: Equatable, Sendable {
    /// Keep awake for this many seconds, or until stopped when nil.
    case start(seconds: TimeInterval?)
    case stop
    case panel, usage, settings, dashboard

    /// The longest timer a link may ask for: 24 hours, like any other timer.
    public static let maxMinutes = 24 * 60

    public init?(_ url: URL) {
        guard url.scheme?.lowercased() == "barista" else { return nil }
        switch url.host?.lowercased() {
        case "start":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            // Only a link that leaves minutes out may run until stopped. An empty value is a mistake.
            guard let item = items.first(where: { $0.name == "minutes" }) else { self = .start(seconds: nil); return }
            guard let minutes = item.value.flatMap({ Int($0) }), (0...Self.maxMinutes).contains(minutes) else { return nil }
            self = .start(seconds: minutes == 0 ? nil : TimeInterval(minutes * 60))
        case "stop": self = .stop
        case "panel": self = .panel
        case "usage": self = .usage
        case "settings": self = .settings
        case "dashboard": self = .dashboard
        default: return nil
        }
    }

    public var url: URL {
        switch self {
        case .start(let seconds): URL(string: "barista://start?minutes=\(Int((seconds ?? 0) / 60))")!
        case .stop: URL(string: "barista://stop")!
        case .panel: URL(string: "barista://panel")!
        case .usage: URL(string: "barista://usage")!
        case .settings: URL(string: "barista://settings")!
        case .dashboard: URL(string: "barista://dashboard")!
        }
    }
}
