import AppKit
import UserNotifications

/// Banner notifications ("Saved to ...") with a click that reveals the file in Finder, and the one for an editor that opened
/// behind a full-screen app, whose click brings that editor forward.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    private let center = UNUserNotificationCenter.current()
    private var configured = false

    func configure() {
        guard !configured else { return }
        configured = true
        center.delegate = self
    }

    func requestAuthorizationIfNeeded() {
        center.getNotificationSettings { [center] settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert]) { _, _ in }
        }
    }

    func post(title: String, body: String, fileURL: URL? = nil) {
        guard Preferences.showNotifications else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let fileURL { content.userInfo = ["path": fileURL.path] }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        center.add(request)
    }

    /// The "editor is waiting" notification. A request with an identifier that is already showing replaces that notification, so
    /// the single-notification mode never stacks them; the old one is removed first so the new banner is not swallowed either.
    @MainActor
    func post(_ content: EditorNotice.Content) {
        #if DEBUG
        if PlacementProbe.log("NOTICE id=\(content.identifier) title=\(content.title)") { return }
        #endif
        removeDelivered([content.identifier])
        let notification = UNMutableNotificationContent()
        notification.title = content.title
        notification.body = content.body
        notification.userInfo = [EditorNotice.userInfoKey: true]
        center.add(UNNotificationRequest(identifier: content.identifier, content: notification, trigger: nil))
    }

    func removeDelivered(_ identifiers: [String]) {
        #if DEBUG
        if PlacementProbe.log("NOTICE removed ids=\(identifiers.joined(separator: ","))") { return }
        #endif
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let path = info["path"] as? String {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
        if info[EditorNotice.userInfoKey] as? Bool == true {
            Task { @MainActor in EditorNotice.reveal() }
        }
        completionHandler()
    }
}
