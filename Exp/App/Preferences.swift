import CoreLocation
import Foundation
import Observation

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
    /// Settings › Notifications. Everything starts off, for people updating too.
    var notifications: NotificationSettings {
        didSet { defaults.encode(notifications, forKey: Key.notifications) }
    }
    var aiProvider: AIProvider { didSet { defaults.set(aiProvider.rawValue, forKey: Key.provider) } }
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
            Key.photos: true,
            Key.provider: AIProvider.apple.rawValue
        ])
        hasCompletedOnboarding = false
        photosEnabled = true
        calendarEnabled = false
        googleCalendarEnabled = false
        googleAccountIDs = []
        notifications = NotificationSettings()
        aiProvider = .apple
        homeLocation = nil
        showPastEvents = false
        scanRange = .default
        scanStartDate = ScanRange.default.startDate()
        for key in Key.replaced { defaults.removeObject(forKey: key) }
        load()
    }

    /// Reads every value from UserDefaults (registered defaults fill the gaps).
    private func load() {
        hasCompletedOnboarding = defaults.bool(forKey: Key.onboarding)
        photosEnabled = defaults.bool(forKey: Key.photos)
        calendarEnabled = defaults.bool(forKey: Key.calendar)
        googleCalendarEnabled = defaults.bool(forKey: Key.googleCalendar)
        googleAccountIDs = defaults.stringArray(forKey: Key.googleAccounts) ?? []
        notifications = defaults.decoded(forKey: Key.notifications) ?? NotificationSettings()
        aiProvider = AIProvider(rawValue: defaults.string(forKey: Key.provider) ?? "") ?? .apple
        showPastEvents = defaults.bool(forKey: Key.showPast)
        // Before this setting, exp. read the past year.
        scanRange = ScanRange(rawValue: defaults.string(forKey: Key.scanRange) ?? "")
            ?? (defaults.bool(forKey: Key.onboarding) ? .oneYear : .default)
        scanStartDate = defaults.object(forKey: Key.scanStart) as? Date ?? scanRange.startDate()
        homeLocation = defaults.data(forKey: Key.home).flatMap { try? JSONDecoder().decode(HomeLocation.self, from: $0) }
    }

    /// Any range, counted from today. Onboarding sets the default one.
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
        static let notifications = "notifications.settings"
        static let provider = "ai.provider"
        static let home = "location.home"
        static let showPast = "filter.showPast"
        static let scanRange = "scan.range"
        static let scanStart = "scan.startDate"

        static let all = [onboarding, photos, calendar, googleCalendar, googleAccounts, notifications, provider, home, showPast,
                          scanRange, scanStart]

        /// From when digests and nudges were on unless turned off. A stored "on" can't be told from the default, so
        /// none of them carries over.
        static let replaced = ["digest.morning.enabled", "digest.morning.hour", "digest.weekly.enabled", "digest.weekly.day",
                               "nudges.nearby.enabled", "location.askedAlways"]
    }
}

/// A home city or neighbourhood the person picked in Settings.
nonisolated struct HomeLocation: Codable, Equatable, Sendable {
    var name: String
    var latitude: Double
    var longitude: Double

    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}
