import UserNotifications

/// Clicking a notification: the weekly summary opens History, a limit alert opens Usage & Limits, and any
/// other (a session ended) opens the panel.
/// macOS calls these on a background queue, so nothing here is main-actor isolated (see the 0.0.6 crash).
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    @MainActor var onOpen: ((UsageTab?) -> Void)?
    /// "Keep awake 1 more hour" on a session-ended notification.
    @MainActor var onKeepAwake: ((TimeInterval) -> Void)?

    static let sessionCategory = "session-ended", limitCategory = "limit", weeklyCategory = "weekly"
    static let keepAwakeHour = "keep-awake-hour", openUsage = "open-usage", openHistory = "open-history"
    static var categories: Set<UNNotificationCategory> {
        [UNNotificationCategory(identifier: sessionCategory,
                                actions: [UNNotificationAction(identifier: keepAwakeHour, title: "Keep Awake 1 More Hour")],
                                intentIdentifiers: []),
         UNNotificationCategory(identifier: limitCategory,
                                actions: [UNNotificationAction(identifier: openUsage, title: "Open Usage & Limits", options: .foreground)],
                                intentIdentifiers: []),
         UNNotificationCategory(identifier: weeklyCategory,
                                actions: [UNNotificationAction(identifier: openHistory, title: "Open History", options: .foreground)],
                                intentIdentifiers: [])]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let open = response.notification.request.content.userInfo["open"] as? String
        let action = response.actionIdentifier
        Task { @MainActor in
            switch action {
            case Self.keepAwakeHour: self.onKeepAwake?(3600)
            case UNNotificationDismissActionIdentifier: break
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
