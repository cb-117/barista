import CryptoKit
import UIKit

@MainActor
final class PushDelegate: NSObject, UIApplicationDelegate {
    static let store = CompanionStore()

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken data: Data) {
        guard Self.store.wakeID != nil else {
            application.unregisterForRemoteNotifications()
            return
        }
        let token = data.map { String(format: "%02x", $0) }.joined()
        Self.store.token = token
        Self.store.fingerprint = SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
        Task { await Self.store.backgroundRefresh() }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        guard Self.store.wakeID != nil else { return }
        Self.store.error = "Remote refresh unavailable. Check push provisioning and network access."
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completion: @escaping (UIBackgroundFetchResult) -> Void) {
        Task { completion(await Self.store.backgroundRefresh() ? .newData : .noData) }
    }
}
