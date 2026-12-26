import CoreLocation
import Foundation

/// One notification to send at a set time.
nonisolated struct PlannedNotification: Equatable, Sendable {
    var identifier: String
    var title: String
    var body: String
    var date: Date
    /// Opened by a tap. Nil when it's about several, which opens To-do.
    var experienceID: UUID?
}

/// A calendar event with a place. Its name isn't kept, so it can't end up on the lock screen.
nonisolated struct CalendarPlan: Equatable, Sendable {
    var start: Date
    var latitude: Double
    var longitude: Double

    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}

/// What the morning and weekly digests say, and when. A digest with nothing to say isn't sent.
nonisolated struct DigestPlanner {
    static let morningPrefix = "digest.morning."
    static let weeklyPrefix = "digest.weekly."
    static let morningsAhead = 7
    static let weeksAhead = 2

    /// A saved experience that isn't done.
    struct Item: Equatable, Sendable {
        var id: UUID
        var name: String
        var category: ExperienceCategory
        /// For kinds that happen on a date (`Experience.datedEvent`).
        var eventDate: Date?
        var latitude: Double?
        var longitude: Double?

        var location: CLLocation? {
            guard let latitude, let longitude else { return nil }
            return CLLocation(latitude: latitude, longitude: longitude)
        }
    }

    var settings: NotificationSettings
    var active: ActiveNotifications
    var items: [Item]
    var plans: [CalendarPlan]
    var calendar = Calendar.current
    var locale = Locale.current

    // MARK: When

    func notifications(now: Date) -> [PlannedNotification] {
        let weekly = active.weekly ? weeklyDigests(now: now) : []
        // Both due within an hour: only the weekly one.
        let mornings = (active.morning ? morningDigests(now: now) : []).filter { morning in
            !weekly.contains { abs($0.date.timeIntervalSince(morning.date)) <= 3600 }
        }
        return mornings + weekly
    }

    /// The last moment the digests planned at `now` look at, so the calendar is read no further.
    func horizon(now: Date) -> Date {
        let days = active.weekly ? (Self.weeksAhead + 1) * 7 : Self.morningsAhead + 1
        return calendar.date(byAdding: .day, value: days, to: now) ?? now
    }

    private func morningDigests(now: Date) -> [PlannedNotification] {
        (0..<Self.morningsAhead).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                  settings.morning.days.includes(day, calendar: calendar),
                  let date = settings.morning.time.on(day, calendar: calendar), date > now
            else { return nil }
            let entries = entries(from: date, days: 1)
            guard let text = morningText(entries) else { return nil }
            return PlannedNotification(identifier: Self.morningPrefix + dayKey(date), title: "This morning", body: text, date: date,
                                       experienceID: entries.count == 1 ? entries[0].item.id : nil)
        }
    }

    private func weeklyDigests(now: Date) -> [PlannedNotification] {
        let today = calendar.startOfDay(for: now)
        let days = (0..<(Self.weeksAhead + 1) * 7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        return days
            .filter { calendar.component(.weekday, from: $0) == settings.weekly.day.rawValue }
            .compactMap { settings.weekly.time.on($0, calendar: calendar) }
            .filter { $0 > now }
            .prefix(Self.weeksAhead)
            .compactMap { date in
                let entries = entries(from: date, days: 7)
                guard let text = weeklyText(entries, sentOn: date) else { return nil }
                return PlannedNotification(identifier: Self.weeklyPrefix + dayKey(date), title: "Your week ahead", body: text, date: date,
                                           experienceID: entries.count == 1 ? entries[0].item.id : nil)
            }
    }

    private func dayKey(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    // MARK: What

    /// Something to say: a saved event, or a saved place near a plan.
    struct Entry {
        var item: Item
        var date: Date
        /// Metres from the plan at `date`. Nil for an event.
        var distance: CLLocationDistance?
        var hasTime = true
    }

    /// What's on from `start` to the end of that day, or of the last of `days` days: by date, each experience once.
    func entries(from start: Date, days: Int) -> [Entry] {
        let firstDay = calendar.startOfDay(for: start)
        guard let end = calendar.date(byAdding: .day, value: days, to: firstDay) else { return [] }
        var found: [Entry] = []
        if settings.digests.events {
            found += items.compactMap { item in
                guard let date = item.eventDate, date >= firstDay, date < end else { return nil }
                // Midnight is a date with no time.
                let hasTime = date != calendar.startOfDay(for: date)
                guard !hasTime || date >= start else { return nil }
                return Entry(item: item, date: date, hasTime: hasTime)
            }
        }
        let events = Set(found.map(\.item.id))
        if active.plans {
            for plan in plans where plan.start >= start && plan.start < end {
                guard let match = closest(to: plan), !events.contains(match.item.id) else { continue }
                found.append(match)
            }
        }
        var seen = Set<UUID>()
        return found.sorted { $0.date < $1.date }.filter { seen.insert($0.item.id).inserted }
    }

    /// The closest saved place someone could drop in on around a plan: not a film, not somewhere to stay, and not an
    /// event on another day.
    private func closest(to plan: CalendarPlan) -> Entry? {
        items.compactMap { item -> Entry? in
            guard item.category.hasPlace, item.category != .stay, let place = item.location else { return nil }
            if let date = item.eventDate, !calendar.isDate(date, inSameDayAs: plan.start) { return nil }
            let distance = place.distance(from: plan.location)
            guard distance <= settings.digests.plansDistance.meters else { return nil }
            return Entry(item: item, date: plan.start, distance: distance)
        }
        .min { ($0.distance ?? 0) < ($1.distance ?? 0) }
    }

    /// "The Riverside Night Market you saved is tonight at 6 PM. Plus 1 more today." Events first, then places near plans.
    private func morningText(_ entries: [Entry]) -> String? {
        guard let first = entries.first(where: { $0.distance == nil }) ?? entries.first else { return nil }
        var text: String
        if let distance = first.distance {
            text = "Your \(time(first.date)) plan is \(away(distance)) \(first.item.name), which you saved."
        } else {
            let name = first.item.name.lowercased().hasPrefix("the ") ? String(first.item.name.dropFirst(4)) : first.item.name
            text = "The \(name) you saved is \(todayPhrase(first))."
        }
        if entries.count > 1 { text += " Plus \(entries.count - 1) more today." }
        return text
    }

    /// "On Wednesday, your 10 AM plan is about a 10 min walk from Hollow Oak Furniture. Paper Lanterns live is on
    /// Thursday. Plus 2 more."
    private func weeklyText(_ entries: [Entry], sentOn day: Date) -> String? {
        guard !entries.isEmpty else { return nil }
        var sentences = entries.prefix(2).map { entry in
            let isToday = calendar.isDate(entry.date, inSameDayAs: day)
            let weekday = Weekday(rawValue: calendar.component(.weekday, from: entry.date))?.label ?? ""
            guard let distance = entry.distance else {
                return "\(entry.item.name) is \(isToday ? todayPhrase(entry) : "on \(weekday)")."
            }
            return "\(isToday ? "Today" : "On \(weekday)"), your \(time(entry.date)) plan is \(away(distance)) \(entry.item.name)."
        }
        if entries.count > 2 { sentences.append("Plus \(entries.count - 2) more.") }
        return sentences.joined(separator: " ")
    }

    // MARK: Wording

    /// "today", "today at 2 PM" or "tonight at 6 PM".
    private func todayPhrase(_ entry: Entry) -> String {
        guard entry.hasTime else { return "today" }
        return "\(calendar.component(.hour, from: entry.date) >= 17 ? "tonight" : "today") at \(time(entry.date))"
    }

    /// "6 PM", "6:30 PM", or "18:00" on a 24-hour iPhone.
    func time(_ date: Date) -> String {
        let is24Hour = [.zeroToTwentyThree, .oneToTwentyFour].contains(locale.hourCycle)
        var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .hour(.defaultDigits(amPM: .abbreviated))
        if is24Hour || calendar.component(.minute, from: date) != 0 { style = style.minute(.twoDigits) }
        return date.formatted(style)
    }

    /// "about a 5 min walk from" at 80 m a minute in a straight line, rounded up to 5; past 20 min, "about 3 km from".
    private func away(_ meters: CLLocationDistance) -> String {
        let minutes = max(5, Int((meters / 80 / 5).rounded(.up)) * 5)
        return minutes > 20 ? "about \(DistanceChoice.text(meters, locale: locale)) from" : "about a \(minutes) min walk from"
    }
}

extension DigestPlanner.Item {
    init(_ experience: Experience) {
        let coordinate = experience.mapCoordinate
        self.init(id: experience.id, name: experience.name, category: experience.category, eventDate: experience.datedEvent,
                  latitude: coordinate?.latitude, longitude: coordinate?.longitude)
    }
}
