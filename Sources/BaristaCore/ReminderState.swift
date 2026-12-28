import Foundation

public enum QuietHours {
    public static func contains(hour: Int, start: Int, end: Int) -> Bool {
        start <= end ? (start..<end).contains(hour) : hour >= start || hour < end
    }
}

/// Alerts are per episode. A brief dip below a threshold cannot repeatedly notify.
public struct ReminderState: Sendable {
    private var batteryStop: Date?
    private var warned: Date?
    private var active = Set<String>()
    private var last: [String: Date] = [:]
    public init() {}

    /// The session manager ends all leases in a single battery protection event at the same time.
    public mutating func shouldNotify(reason: EndReason, scheduled: Bool, muted: Bool, endedAt: Date) -> Bool {
        if reason == .batteryLow {
            guard batteryStop != endedAt else { return false }
            batteryStop = endedAt
            return true
        }
        guard !muted else { return false }
        switch reason {
        case .expired, .processExited: return true
        case .released: return !scheduled
        default: return false
        }
    }

    public mutating func timerDue(_ end: Date?, at now: Date) -> Bool {
        guard let end, end != warned, end > now, end.timeIntervalSince(now) <= 300 else { return false }
        warned = end
        return true
    }

    public mutating func began(_ key: String, active condition: Bool, at now: Date) -> Bool {
        guard condition else { active.remove(key); return false }
        guard active.insert(key).inserted, now.timeIntervalSince(last[key] ?? .distantPast) >= 1800 else { return false }
        last[key] = now
        return true
    }
}
