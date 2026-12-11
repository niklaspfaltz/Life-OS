import StandardIntegrations
import StandardShared
import UIKit
import UserNotifications

/// Notification presentation and taps, and the background push that wakes STANDARD when a
/// Claude app queued a change. A tapped notification carries a `standard://` link in
/// `userInfo["link"]`; it is delivered once the window exists.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Set by STANDARDApp.init (also for launches without a window).
    @MainActor static var model: AppModel?
    @MainActor private var pendingLink: URL?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    /// iPhone stays upright except on the standby screen; iPad turns freely.
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        return MainActor.assumeIsolated { OrientationPolicy.allowsLandscape } ? .allButUpsideDown : .portrait
    }

    @MainActor
    func deliverPendingLink() {
        guard let link = pendingLink, let model = Self.model else { return }
        pendingLink = nil
        model.open(link)
    }

    // MARK: Remote notifications (Claude commands)

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        #if DEBUG
        let environment = "development"
        #else
        let environment = "production"
        #endif
        Task { @MainActor in
            await Self.model?.bridge.didReceiveDeviceToken(deviceToken, environment: environment)
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Without a token, Claude's changes are applied when STANDARD opens; nothing else depends on it.
        print("Remote notifications unavailable: \(error.localizedDescription)")
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        guard userInfo["standard"] as? String == "commands" else {
            completionHandler(.noData)
            return
        }
        Task { @MainActor in
            guard let model = Self.model else {
                completionHandler(.failed)
                return
            }
            await model.handleCommandsPush()
            completionHandler(model.bridge.lastError == nil ? .newData : .failed)
        }
    }

    // MARK: Local notifications

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let raw = response.notification.request.content.userInfo["link"] as? String
        DispatchQueue.main.async {
            if let raw, let url = URL(string: raw) {
                MainActor.assumeIsolated {
                    if let model = Self.model { model.open(url) } else { self.pendingLink = url }
                }
            }
            completionHandler()
        }
    }
}
