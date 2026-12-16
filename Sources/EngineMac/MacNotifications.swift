import EngineCore
import Foundation
import UserNotifications

/// macOS notifications for the work done in the background: a note ready to look at, a transcript or a note that
/// did not work out. A click opens the panel on that recording.
@MainActor
package final class MacNotifications: NotificationService {
    package init() {}

    private let delegate = Delegate()

    /// Asks the permission once (macOS remembers the answer) and listens to the clicks.
    package func setUp(onOpen: @escaping (URL) -> Void) {
        delegate.onOpen = onOpen
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            guard !granted else { return }
            AppLog.write("notifications not allowed\(error.map { ": \($0.localizedDescription)" } ?? ""): notes ready show only in the panel")
        }
    }

    package func post(title: String, body: String, folder: URL) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["cartella": folder.path]
        let request = UNNotificationRequest(identifier: "\(folder.lastPathComponent) \(title)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { AppLog.write("notification not shown: \(error.localizedDescription)") }
        }
    }

    @MainActor private final class Delegate: NSObject, UNUserNotificationCenterDelegate {
        var onOpen: ((URL) -> Void)?

        /// Shown also when the app is the one in front (it always is, from the menu bar)
        nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
            completionHandler([.banner, .list, .sound])
        }

        nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                    withCompletionHandler completionHandler: @escaping () -> Void) {
            let path = response.notification.request.content.userInfo["cartella"] as? String
            DispatchQueue.main.async {
                if let path { self.onOpen?(URL(fileURLWithPath: path)) }
                completionHandler()
            }
        }
    }
}
