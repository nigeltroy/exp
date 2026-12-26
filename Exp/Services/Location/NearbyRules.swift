import CoreLocation
import Foundation

/// When each saved place last nudged. A place never nudges twice in 30 days, so today's entries are also today's count.
nonisolated struct NudgeLog: Codable, Equatable, Sendable {
    static let quietDays = 30

    private(set) var lastNudged: [UUID: Date] = [:]

    func isQuiet(_ id: UUID, now: Date, calendar: Calendar = .current) -> Bool {
        guard let last = lastNudged[id], let end = calendar.date(byAdding: .day, value: Self.quietDays, to: last) else { return false }
        return now < end
    }

    func count(on day: Date, calendar: Calendar = .current) -> Int {
        lastNudged.values.filter { calendar.isDate($0, inSameDayAs: day) }.count
    }

    mutating func note(_ id: UUID, at now: Date, calendar: Calendar = .current) {
        lastNudged = lastNudged.filter { isQuiet($0.key, now: now, calendar: calendar) }
        lastNudged[id] = now
    }
}

/// Which saved places are watched, and whether reaching one nudges now.
nonisolated enum NearbyRules {
    /// iOS allows 20 watched regions per app.
    static let maxWatched = 20

    struct Place: Equatable, Sendable {
        var id: UUID
        var category: ExperienceCategory
        var isDone: Bool
        /// For kinds that happen on a date (`Experience.datedEvent`).
        var eventDate: Date?
        var latitude: Double
        var longitude: Double

        var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
    }

    /// The more recent of two readings. exp.'s own is old after iOS wakes it somewhere else.
    static func newest(_ first: CLLocation?, _ second: CLLocation?) -> CLLocation? {
        [first, second].compactMap(\.self).max { $0.timestamp < $1.timestamp }
    }

    /// Could nudge once someone gets there, at the right time of day.
    static func canNudge(_ place: Place, settings: NotificationSettings, log: NudgeLog, now: Date, calendar: Calendar = .current) -> Bool {
        guard !place.isDone, settings.pickedCategories.contains(place.category) else { return false }
        if let date = place.eventDate, date < calendar.startOfDay(for: now) { return false }
        return !log.isQuiet(place.id, now: now, calendar: calendar)
    }

    /// The closest places that could nudge. With no idea where the iPhone is, the ones watched already stay.
    static func watched(_ places: [Place], near here: CLLocation?, current: Set<UUID>, settings: NotificationSettings,
                        log: NudgeLog, now: Date, calendar: Calendar = .current) -> [Place] {
        let open = places.filter { canNudge($0, settings: settings, log: log, now: now, calendar: calendar) }
        guard open.count > maxWatched else { return open }
        let ranked: [Place]
        if let here {
            ranked = open.map { ($0, $0.location.distance(from: here)) }.sorted { $0.1 < $1.1 }.map(\.0)
        } else {
            ranked = open.filter { current.contains($0.id) } + open.filter { !current.contains($0.id) }
        }
        return Array(ranked.prefix(maxWatched))
    }

    /// Reaching `place` now: nudge, or stay quiet.
    static func shouldNudge(_ place: Place, settings: NotificationSettings, log: NudgeLog, now: Date, calendar: Calendar = .current) -> Bool {
        guard canNudge(place, settings: settings, log: log, now: now, calendar: calendar),
              isInHours(ClockTime(now, calendar: calendar), from: settings.nearby.from, until: settings.nearby.until)
        else { return false }
        let limit = settings.nearby.dailyLimit
        return limit == .none || log.count(on: now, calendar: calendar) < limit.rawValue
    }

    /// Past midnight when `from` is the later one, and all day when they're equal.
    static func isInHours(_ time: ClockTime, from: ClockTime, until: ClockTime) -> Bool {
        if from == until { return true }
        if from.minutes < until.minutes { return time.minutes >= from.minutes && time.minutes < until.minutes }
        return time.minutes >= from.minutes || time.minutes < until.minutes
    }

    /// "You’re close to the furniture store you snapped: Hollow Oak Furniture. Mon–Sat 10 AM–7 PM."
    static func body(name: String, summary: String, category: ExperienceCategory, verb: String, openingHours: String?) -> String {
        var what = summary.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if what.isEmpty { what = category == .other ? "place" : category.label.lowercased() }
        var body = "You’re close to the \(what) you \(verb): \(name)."
        if let openingHours { body += " \(openingHours)." }
        return body
    }
}
