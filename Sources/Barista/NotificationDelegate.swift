import UserNotifications

/// Clicking a notification: the weekly summary opens History, a limit alert opens Usage & Limits, and any
/// other (a session ended) opens the panel.
/// macOS calls these on a background queue, so nothing here is main-actor isolated (see the 0.0.6 crash).
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    @MainActor var onOpen: ((UsageTab?) -> Void)?
    @MainActor var onOpenWeek: ((Date) -> Void)?
    /// "Keep awake 1 more hour" on a session-ended notification.
    @MainActor var onKeepAwake: ((TimeInterval) -> Void)?

    @MainActor var extendTimer: ((String) -> Void)?
    @MainActor var openDashboard: (() -> Void)?
    @MainActor var snooze: (() -> Void)?
    static let timerCategory = "timer-ending", workloadCategory = "workload"
    static let sessionCategory = "session-ended", limitCategory = "limit", weeklyCategory = "weekly"
    static let keepAwakeHour = "keep-awake-hour", openUsage = "open-usage", openHistory = "open-history"
    static var categories: Set<UNNotificationCategory> {
        let mute = UNNotificationAction(identifier: "snooze", title: "Mute for 1 Hour")
        return [UNNotificationCategory(identifier: timerCategory,
                                actions: [UNNotificationAction(identifier: "extend", title: "Add 30 Minutes"), mute],
                                intentIdentifiers: []),
         UNNotificationCategory(identifier: workloadCategory,
                                actions: [UNNotificationAction(identifier: "dashboard", title: "Open Dashboard", options: .foreground), mute],
                                intentIdentifiers: []),
         UNNotificationCategory(identifier: sessionCategory,
                                actions: [UNNotificationAction(identifier: keepAwakeHour, title: "Keep Awake 1 More Hour"), mute],
                                intentIdentifiers: []),
         UNNotificationCategory(identifier: limitCategory,
                                actions: [UNNotificationAction(identifier: openUsage, title: "Open Limits", options: .foreground), mute],
                                intentIdentifiers: []),
         UNNotificationCategory(identifier: weeklyCategory,
                                actions: [UNNotificationAction(identifier: openHistory, title: "Open Activity", options: .foreground), mute],
                                intentIdentifiers: [])]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let open = response.notification.request.content.userInfo["open"] as? String
        let timer = response.notification.request.content.userInfo["timer"] as? String
        let week = (response.notification.request.content.userInfo["week"] as? Double).map(Date.init(timeIntervalSince1970:))
        let action = response.actionIdentifier
        Task { @MainActor in
            switch action {
            case "extend": if let timer { self.extendTimer?(timer) }
            case "dashboard": self.openDashboard?()
            case "snooze": self.snooze?()
            case UNNotificationDefaultActionIdentifier where open == "dashboard": self.openDashboard?()
            case Self.keepAwakeHour: self.onKeepAwake?(3600)
            case UNNotificationDismissActionIdentifier: break
            case Self.openHistory where week != nil, UNNotificationDefaultActionIdentifier where open == "history" && week != nil: if let week { self.onOpenWeek?(week) }
            case Self.openHistory: self.onOpen?(.history)
            case Self.openUsage: self.onOpen?(.overview)
            default: self.onOpen?(open == "history" ? .history : open == "overview" ? .overview : nil)
            }
        }
        completionHandler()
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
