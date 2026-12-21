import Foundation
import UserNotifications
import EventKit

/// Plans the morning and weekly digests as dated, one-off notifications for the days ahead, so each one can
/// say something specific. Re-run whenever experiences or settings change, and from the daily refresh task.
enum DigestScheduler {
    static let morningPrefix = "digest.morning."
    static let weeklyPrefix = "digest.weekly."
    static let daysAhead = 7

    /// A plain snapshot so planning doesn't touch SwiftData objects.
    struct Item: Sendable {
        var name: String
        var eventDate: Date?
    }

    static func reschedule(
        preferences: Preferences,
        items: [Item],
        notificationsGranted: Bool,
        eventStore: (store: EKEventStore, calendars: [EKCalendar])?,
        now: Date = .now,
        calendar: Calendar = .current
    ) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter { $0.hasPrefix(morningPrefix) || $0.hasPrefix(weeklyPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: stale)

        guard notificationsGranted else { return }

        var requests: [UNNotificationRequest] = []
        if preferences.morningDigestEnabled {
            requests += morningRequests(hour: preferences.morningHour.rawValue, items: items, eventStore: eventStore, now: now, calendar: calendar)
        }
        if preferences.weeklyDigestEnabled {
            requests += weeklyRequests(day: preferences.weeklyDay, hour: preferences.morningHour.rawValue, items: items, now: now, calendar: calendar)
        }
        for request in requests {
            try? await center.add(request)
        }
    }

    // MARK: Morning

    static func morningRequests(hour: Int, items: [Item], eventStore: (store: EKEventStore, calendars: [EKCalendar])?, now: Date, calendar: Calendar) -> [UNNotificationRequest] {
        (0..<daysAhead).compactMap { offset -> UNNotificationRequest? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                  let fireDate = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day),
                  fireDate > now,
                  let body = morningBody(for: day, items: items, eventStore: eventStore, calendar: calendar)
            else { return nil }

            let content = UNMutableNotificationContent()
            content.title = "This morning"
            content.body = body
            content.sound = .default
            content.threadIdentifier = "digest"
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            return UNNotificationRequest(identifier: morningPrefix + day.formatted(.iso8601.year().month().day()), content: content, trigger: trigger)
        }
    }

    /// "The night market you saved is tonight at 6 PM. You're free after 5." or nil when nothing is on.
    static func morningBody(for day: Date, items: [Item], eventStore: (store: EKEventStore, calendars: [EKCalendar])?, calendar: Calendar) -> String? {
        let today = items.filter { item in item.eventDate.map { calendar.isDate($0, inSameDayAs: day) } ?? false }
        let soonEnd = calendar.date(byAdding: .day, value: 4, to: day) ?? day
        let comingUp = items.filter { item in
            guard let date = item.eventDate else { return false }
            return !calendar.isDate(date, inSameDayAs: day) && date > day && date < soonEnd
        }

        var sentences: [String] = []
        if let first = today.first, let date = first.eventDate {
            let when = timePhrase(date, calendar: calendar)
            sentences.append("The \(first.name) you saved is \(when).")
            if today.count > 1 { sentences.append("Plus \(today.count - 1) more today.") }
            if let free = freeAfter(on: day, eventStore: eventStore, calendar: calendar) {
                sentences.append("You're free after \(free).")
            }
        } else if let next = comingUp.first, let date = next.eventDate {
            sentences.append("Coming up: \(next.name), \(date.formatted(.dateTime.weekday(.wide))).")
        } else {
            return nil
        }
        return sentences.joined(separator: " ")
    }

    static func timePhrase(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = components.hour, hour != 0 || components.minute != 0 else { return "today" }
        let time = components.minute == 0
            ? date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)))
            : date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute(.twoDigits))
        return hour >= 17 ? "tonight at \(time)" : "today at \(time)"
    }

    /// End of the last calendar event between noon and 8 PM, e.g. "5".
    static func freeAfter(on day: Date, eventStore: (store: EKEventStore, calendars: [EKCalendar])?, calendar: Calendar) -> String? {
        guard let eventStore, !eventStore.calendars.isEmpty,
              EKEventStore.authorizationStatus(for: .event) == .fullAccess,
              let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day),
              let evening = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: day)
        else { return nil }
        let predicate = eventStore.store.predicateForEvents(withStart: noon, end: evening, calendars: eventStore.calendars)
        let lastEnd = eventStore.store.events(matching: predicate)
            .filter { !$0.isAllDay }
            .map(\.endDate)
            .max()
        guard let lastEnd else { return nil }
        let minute = calendar.component(.minute, from: lastEnd)
        return minute == 0
            ? lastEnd.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)))
            : lastEnd.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits))
    }

    // MARK: Weekly

    static func weeklyRequests(day: DigestDay, hour: Int, items: [Item], now: Date, calendar: Calendar) -> [UNNotificationRequest] {
        guard !items.isEmpty else { return [] }
        var requests: [UNNotificationRequest] = []
        var searchFrom = now
        for _ in 0..<2 {
            guard let fireDate = calendar.nextDate(
                after: searchFrom,
                matching: DateComponents(hour: hour, minute: 0, weekday: day.weekday),
                matchingPolicy: .nextTime
            ) else { break }
            searchFrom = fireDate

            let weekEnd = calendar.date(byAdding: .day, value: 7, to: fireDate) ?? fireDate
            let dated = items.filter { item in
                guard let date = item.eventDate else { return false }
                return date >= fireDate && date < weekEnd
            }
            let content = UNMutableNotificationContent()
            content.title = "Your week ahead"
            content.body = weeklyBody(total: items.count, dated: dated)
            content.sound = .default
            content.threadIdentifier = "digest"
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            requests.append(UNNotificationRequest(
                identifier: weeklyPrefix + fireDate.formatted(.iso8601.year().month().day()),
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            ))
        }
        return requests
    }

    static func weeklyBody(total: Int, dated: [Item]) -> String {
        let saved = total == 1 ? "1 experience to try" : "\(total) experiences to try"
        guard !dated.isEmpty else { return "You have \(saved). Pick one for this week." }
        let names = dated.prefix(2).map(\.name).joined(separator: " and ")
        let more = dated.count > 2 ? " and \(dated.count - 2) more" : ""
        return "You have \(saved). On this week: \(names)\(more)."
    }
}
