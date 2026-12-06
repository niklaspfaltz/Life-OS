import StandardIntegrations
import UIKit
import UserNotifications

/// Notification presentation and taps. A tapped notification carries a `standard://` link
/// in `userInfo["link"]`; it is delivered once the app model exists.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private weak var model: AppModel?
    private var pendingLink: URL?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    @MainActor
    func attach(_ model: AppModel) {
        self.model = model
        if let link = pendingLink {
            pendingLink = nil
            model.open(link)
        }
    }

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
                    if let model = self.model { model.open(url) } else { self.pendingLink = url }
                }
            }
            completionHandler()
        }
    }
}
