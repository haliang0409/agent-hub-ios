import Foundation
import UserNotifications

/// Local notifications for "done" / "waiting" events that arrive over /api/events while the app runs.
/// (No push: the server only offers ntfy/Bark/webhooks; see README.)
final class NotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = NotificationCenterDelegate()

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let name = response.notification.request.content.userInfo["name"] as? String
        guard let name else { return }
        await MainActor.run {
            NotificationCenter.default.post(name: .openSession, object: nil, userInfo: ["name": name])
        }
    }
}

extension Notification.Name {
    static let openSession = Notification.Name("AgentHubOpenSession")
}

enum LocalNotifier {
    static func requestAuthorization() async {
        let c = UNUserNotificationCenter.current()
        let settings = await c.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await c.requestAuthorization(options: [.alert, .sound, .badge])
        }
    }

    static func post(title: String, body: String, sessionName: String?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let sessionName {
            content.userInfo = ["name": sessionName]
            content.threadIdentifier = sessionName
        }
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { _ in }
    }
}
