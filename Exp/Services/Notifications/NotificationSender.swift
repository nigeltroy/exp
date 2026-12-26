import Foundation
import UserNotifications

/// Hands notifications to iOS.
enum NotificationSender {
    /// `userInfo` key with the UUID of the one experience a notification names.
    nonisolated static let experienceKey = "experienceID"

    /// Swaps everything pending under these identifier prefixes for `planned`. One already pending under the same
    /// identifier is replaced in place.
    static func replacePending(prefixes: [String], with planned: [PlannedNotification], calendar: Calendar = .current) async {
        let center = UNUserNotificationCenter.current()
        let keep = Set(planned.map(\.identifier))
        let stale = await center.pendingNotificationRequests().map(\.identifier).filter { id in
            prefixes.contains { id.hasPrefix($0) } && !keep.contains(id)
        }
        center.removePendingNotificationRequests(withIdentifiers: stale)
        for notification in planned {
            let when = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: notification.date)
            await add(notification, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
        }
    }

    static func sendNow(_ notification: PlannedNotification) async {
        await add(notification, trigger: nil)
    }

    private static func add(_ notification: PlannedNotification, trigger: UNNotificationTrigger?) async {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = .default
        // "digest", "nearby": each kind is a stack of its own.
        content.threadIdentifier = String(notification.identifier.prefix { $0 != "." })
        if let id = notification.experienceID { content.userInfo = [experienceKey: id.uuidString] }
        try? await UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: notification.identifier, content: content, trigger: trigger))
    }
}
