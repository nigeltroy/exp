import CoreLocation
import Foundation
import Observation

/// Morning digest time, 7 to 10 AM.
nonisolated enum DigestHour: Int, CaseIterable, Identifiable, Codable, Sendable {
    case seven = 7, eight = 8, nine = 9, ten = 10

    var id: Int { rawValue }
    /// "8 AM"
    var label: String { "\(rawValue) AM" }
    /// "8:00 AM", as shown on the sample notification.
    var clockLabel: String { "\(rawValue):00 AM" }
}

/// Weekly digest day.
nonisolated enum DigestDay: String, CaseIterable, Identifiable, Codable, Sendable {
    case friday, saturday, sunday, monday

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .friday: "Fri"
        case .saturday: "Sat"
        case .sunday: "Sun"
        case .monday: "Mon"
        }
    }

    var fullLabel: String {
        switch self {
        case .friday: "Friday"
        case .saturday: "Saturday"
        case .sunday: "Sunday"
        case .monday: "Monday"
        }
    }

    /// `Calendar` weekday number (Sunday = 1).
    var weekday: Int {
        switch self {
        case .sunday: 1
        case .monday: 2
        case .friday: 6
        case .saturday: 7
        }
    }
}

/// Who reads photos. Apple runs on device; the others need the user's own API key.
nonisolated enum AIProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case apple, claude, gemini, openai

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .apple: "Apple"
        case .claude: "Claude"
        case .gemini: "Gemini"
        case .openai: "OpenAI"
        }
    }

    var needsKey: Bool { self != .apple }

    static var keyed: [AIProvider] { allCases.filter(\.needsKey) }
}

/// User choices, persisted in UserDefaults. Shared through the environment.
@Observable
final class Preferences {
    private let defaults: UserDefaults

    var hasCompletedOnboarding: Bool { didSet { defaults.set(hasCompletedOnboarding, forKey: Key.onboarding) } }
    /// Photos as a source. Access is granted in iOS; this lets the user turn the source off and on in exp.
    var photosEnabled: Bool { didSet { defaults.set(photosEnabled, forKey: Key.photos) } }
    /// Apple Calendar: every calendar on the iPhone that isn't a Google account (iCloud, Exchange, local).
    var calendarEnabled: Bool { didSet { defaults.set(calendarEnabled, forKey: Key.calendar) } }
    /// Google Calendar, read through the Google account added to iOS (Settings › Apps › Calendar › Calendar Accounts).
    var googleCalendarEnabled: Bool { didSet { defaults.set(googleCalendarEnabled, forKey: Key.googleCalendar) } }
    /// The iOS calendar accounts (EKSource identifiers) the user marked as Google.
    var googleAccountIDs: [String] { didSet { defaults.set(googleAccountIDs, forKey: Key.googleAccounts) } }
    var morningDigestEnabled: Bool { didSet { defaults.set(morningDigestEnabled, forKey: Key.morningEnabled) } }
    var morningHour: DigestHour { didSet { defaults.set(morningHour.rawValue, forKey: Key.morningHour) } }
    var weeklyDigestEnabled: Bool { didSet { defaults.set(weeklyDigestEnabled, forKey: Key.weeklyEnabled) } }
    var weeklyDay: DigestDay { didSet { defaults.set(weeklyDay.rawValue, forKey: Key.weeklyDay) } }
    var nearbyNudgesEnabled: Bool { didSet { defaults.set(nearbyNudgesEnabled, forKey: Key.nearby) } }
    var aiProvider: AIProvider { didSet { defaults.set(aiProvider.rawValue, forKey: Key.provider) } }
    /// Set once exp. has asked for Always location (the first time a nudge was due).
    var hasAskedForAlwaysLocation: Bool { didSet { defaults.set(hasAskedForAlwaysLocation, forKey: Key.askedAlways) } }
    /// Where the person lives. Places in photos with no location (and none borrowed from photos taken
    /// around the same time) are looked up around here before falling back to text alone.
    /// To-do's "Past" filter, which every tab follows: dated experiences whose day has gone by. Off by default.
    var showPastEvents: Bool { didSet { defaults.set(showPastEvents, forKey: Key.showPast) } }
    /// How far back photos are read. Only ever moves further back after onboarding.
    var scanRange: ScanRange { didSet { defaults.set(scanRange.rawValue, forKey: Key.scanRange) } }
    /// The oldest photo date to read, fixed when the range was chosen so the window doesn't creep forward.
    var scanStartDate: Date { didSet { defaults.set(scanStartDate, forKey: Key.scanStart) } }
    var homeLocation: HomeLocation? {
        didSet { defaults.set(homeLocation.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.home) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.morningEnabled: true,
            Key.morningHour: DigestHour.eight.rawValue,
            Key.weeklyEnabled: true,
            Key.weeklyDay: DigestDay.sunday.rawValue,
            Key.nearby: true,
            Key.photos: true,
            Key.provider: AIProvider.apple.rawValue
        ])
        hasCompletedOnboarding = false
        photosEnabled = true
        calendarEnabled = false
        googleCalendarEnabled = false
        googleAccountIDs = []
        morningDigestEnabled = true
        morningHour = .eight
        weeklyDigestEnabled = true
        weeklyDay = .sunday
        nearbyNudgesEnabled = true
        aiProvider = .apple
        hasAskedForAlwaysLocation = false
        homeLocation = nil
        showPastEvents = false
        scanRange = .default
        scanStartDate = ScanRange.default.startDate()
        load()
    }

    /// Reads every value from UserDefaults (registered defaults fill the gaps).
    private func load() {
        hasCompletedOnboarding = defaults.bool(forKey: Key.onboarding)
        photosEnabled = defaults.bool(forKey: Key.photos)
        calendarEnabled = defaults.bool(forKey: Key.calendar)
        googleCalendarEnabled = defaults.bool(forKey: Key.googleCalendar)
        googleAccountIDs = defaults.stringArray(forKey: Key.googleAccounts) ?? []
        morningDigestEnabled = defaults.bool(forKey: Key.morningEnabled)
        morningHour = DigestHour(rawValue: defaults.integer(forKey: Key.morningHour)) ?? .eight
        weeklyDigestEnabled = defaults.bool(forKey: Key.weeklyEnabled)
        weeklyDay = DigestDay(rawValue: defaults.string(forKey: Key.weeklyDay) ?? "") ?? .sunday
        nearbyNudgesEnabled = defaults.bool(forKey: Key.nearby)
        aiProvider = AIProvider(rawValue: defaults.string(forKey: Key.provider) ?? "") ?? .apple
        hasAskedForAlwaysLocation = defaults.bool(forKey: Key.askedAlways)
        showPastEvents = defaults.bool(forKey: Key.showPast)
        // Before this setting, exp. read the past year.
        scanRange = ScanRange(rawValue: defaults.string(forKey: Key.scanRange) ?? "")
            ?? (defaults.bool(forKey: Key.onboarding) ? .oneYear : .default)
        scanStartDate = defaults.object(forKey: Key.scanStart) as? Date ?? scanRange.startDate()
        homeLocation = defaults.data(forKey: Key.home).flatMap { try? JSONDecoder().decode(HomeLocation.self, from: $0) }
    }

    /// Onboarding: any range, counted from today.
    func chooseScanRange(_ range: ScanRange, now: Date = .now) {
        scanRange = range
        scanStartDate = range.startDate(from: now)
    }

    /// Settings: only further back. The start date only ever moves earlier, so photos already read stay read.
    func extendScanRange(to range: ScanRange, now: Date = .now) {
        guard scanRange.canGoBack(to: range) else { return }
        scanRange = range
        scanStartDate = min(scanStartDate, range.startDate(from: now))
    }

    /// Developer builds: forget every choice, so the next screen is onboarding again.
    func resetToDefaults() {
        for key in Key.all { defaults.removeObject(forKey: key) }
        load()
    }

    private enum Key {
        static let onboarding = "onboarding.completed"
        static let photos = "sources.photos"
        static let calendar = "sources.calendar"
        static let googleCalendar = "sources.googleCalendar"
        static let googleAccounts = "sources.googleCalendar.accounts"
        static let morningEnabled = "digest.morning.enabled"
        static let morningHour = "digest.morning.hour"
        static let weeklyEnabled = "digest.weekly.enabled"
        static let weeklyDay = "digest.weekly.day"
        static let nearby = "nudges.nearby.enabled"
        static let provider = "ai.provider"
        static let askedAlways = "location.askedAlways"
        static let home = "location.home"
        static let showPast = "filter.showPast"
        static let scanRange = "scan.range"
        static let scanStart = "scan.startDate"

        static let all = [onboarding, photos, calendar, googleCalendar, googleAccounts, morningEnabled, morningHour,
                          weeklyEnabled, weeklyDay, nearby, provider, askedAlways, home, showPast,
                          scanRange, scanStart]
    }
}

/// A home city or neighbourhood the person picked in Settings.
nonisolated struct HomeLocation: Codable, Equatable, Sendable {
    var name: String
    var latitude: Double
    var longitude: Double

    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}
