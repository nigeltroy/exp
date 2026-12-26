import Foundation

/// A time of day, in the iPhone's own time zone.
nonisolated struct ClockTime: Codable, Hashable, Sendable {
    /// Minutes after midnight, 0 to 1,439.
    var minutes: Int

    init(_ hour: Int, _ minute: Int = 0) { minutes = hour * 60 + minute }

    init(_ date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        self.init(parts.hour ?? 0, parts.minute ?? 0)
    }

    var hour: Int { minutes / 60 }
    var minute: Int { minutes % 60 }

    /// This time on the day of `date`. A time skipped when the clocks change becomes the next one there is.
    func on(_ date: Date, calendar: Calendar = .current) -> Date? {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)
    }

    /// "8:00 AM" or "08:00", as the iPhone shows times.
    var label: String {
        on(.now)?.formatted(date: .omitted, time: .shortened) ?? ""
    }
}

/// Which days the morning digest comes.
nonisolated enum DigestDays: String, CaseIterable, Identifiable, Codable, Sendable {
    case everyDay, weekdays, weekends

    var id: Self { self }

    var label: String {
        switch self {
        case .everyDay: "Every day"
        case .weekdays: "Weekdays"
        case .weekends: "Weekends"
        }
    }

    func includes(_ day: Date, calendar: Calendar) -> Bool {
        let isWeekend = [1, 7].contains(calendar.component(.weekday, from: day))
        return switch self {
        case .everyDay: true
        case .weekdays: !isWeekend
        case .weekends: isWeekend
        }
    }
}

/// `Calendar`'s weekday numbers.
nonisolated enum Weekday: Int, CaseIterable, Identifiable, Codable, Sendable {
    case sunday = 1, monday, tuesday, wednesday, thursday, friday, saturday

    var id: Self { self }

    var label: String {
        switch self {
        case .sunday: "Sunday"
        case .monday: "Monday"
        case .tuesday: "Tuesday"
        case .wednesday: "Wednesday"
        case .thursday: "Thursday"
        case .friday: "Friday"
        case .saturday: "Saturday"
        }
    }
}

/// "Within 150 m", or feet and miles where the iPhone uses them.
nonisolated struct DistanceChoice: Codable, Hashable, Identifiable, Sendable {
    var meters: Double

    var id: Self { self }
    var label: String { "Within \(Self.text(meters))" }

    static let nearby = [150, 300, 500, 1_000].map { DistanceChoice(meters: $0) }
    static let plans = [500, 1_000, 2_000, 5_000].map { DistanceChoice(meters: $0) }

    static func text(_ meters: Double, locale: Locale = .current) -> String {
        let distance = Measurement(value: meters, unit: UnitLength.meters)
        // "0.6 mi": iOS would say "0.62 mi".
        if locale.measurementSystem != .metric, meters >= 500 {
            return distance.converted(to: .miles).formatted(.measurement(
                width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0...1))).locale(locale))
        }
        return distance.formatted(.measurement(width: .abbreviated, usage: .road).locale(locale))
    }
}

/// How many nearby nudges a day.
nonisolated enum DailyLimit: Int, CaseIterable, Identifiable, Codable, Sendable {
    case one = 1, two, three
    case none = 0

    var id: Self { self }
    var label: String { self == .none ? "No limit" : "\(rawValue) a day" }
}

/// Everything on Settings › Notifications. Every switch starts off, for everyone. Options keep their value while
/// their switch is off. Stored as one value, so adding an option later needs only a default here: anything missing or
/// unreadable falls back to it.
nonisolated struct NotificationSettings: Codable, Equatable, Sendable {
    struct Nearby: Codable, Equatable, Sendable {
        var isOn = false
        /// The kinds that don't nudge, so one added to exp. later starts out picked.
        var skippedCategories: Set<ExperienceCategory> = []
        var distance = DistanceChoice.nearby[0]
        var from = ClockTime(9)
        var until = ClockTime(21)
        var dailyLimit = DailyLimit.one
    }

    struct Morning: Codable, Equatable, Sendable {
        var isOn = false
        var days = DigestDays.everyDay
        var time = ClockTime(8)
    }

    struct Weekly: Codable, Equatable, Sendable {
        var isOn = false
        var day = Weekday.sunday
        var time = ClockTime(8)
    }

    /// What both digests are made from.
    struct Digests: Codable, Equatable, Sendable {
        var events = true
        /// Counts only while a calendar source is on (`ActiveNotifications.plans`).
        var plans = true
        var plansDistance = DistanceChoice(meters: 1_000)
    }

    var nearby = Nearby()
    var morning = Morning()
    var weekly = Weekly()
    var digests = Digests()

    init() {}

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, _ fallback: Value) -> Value {
            (try? values.decodeIfPresent(Value.self, forKey: key)) ?? fallback
        }
        nearby = read(.nearby, nearby)
        morning = read(.morning, morning)
        weekly = read(.weekly, weekly)
        digests = read(.digests, digests)
    }

    // MARK: Nearby categories

    /// The 17 kinds with a place, in the order of the Categories screen.
    static let nearbyCategories = ExperienceCategory.allCases.filter(\.hasPlace)

    var pickedCategories: Set<ExperienceCategory> { Set(Self.nearbyCategories).subtracting(nearby.skippedCategories) }

    /// "All", "5 of 17" or "None".
    var categoriesLabel: String {
        let picked = pickedCategories.count, all = Self.nearbyCategories.count
        return picked == all ? "All" : picked == 0 ? "None" : "\(picked) of \(all)"
    }
}

/// What's really on: a switch counts only while iOS allows what it needs. The choice itself stays saved, so it comes
/// back when iOS allows it again.
nonisolated struct ActiveNotifications: Equatable, Sendable {
    var nearby = false
    var morning = false
    var weekly = false
    /// Places near calendar plans, in the digests.
    var plans = false

    init(_ settings: NotificationSettings, notifications: NotificationAccess, location: LocationAccess, hasCalendar: Bool) {
        plans = settings.digests.plans && hasCalendar
        guard notifications == .granted else { return }
        nearby = settings.nearby.isOn && location.isAuthorized
        morning = settings.morning.isOn
        weekly = settings.weekly.isOn
    }

    var anyDigest: Bool { morning || weekly }

    /// The Settings row: "Off" or "2 on".
    var label: String {
        let count = [nearby, morning, weekly].filter { $0 }.count
        return count == 0 ? "Off" : "\(count) on"
    }
}
