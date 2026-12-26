import Foundation
import Observation
import Photos
import PhotosUI
import EventKit
import UserNotifications
import UIKit

/// Photo library access as the UI talks about it.
nonisolated enum PhotoAccess: Equatable, Sendable {
    case notDetermined, full, limited, none

    init(_ status: PHAuthorizationStatus) {
        switch status {
        case .authorized: self = .full
        case .limited: self = .limited
        case .notDetermined: self = .notDetermined
        case .denied, .restricted: self = .none
        @unknown default: self = .none
        }
    }

    /// Value shown on the Settings row.
    var settingsLabel: String {
        switch self {
        case .full: "Full access"
        case .limited: "Selected photos"
        case .none: "No access"
        case .notDetermined: "Not set"
        }
    }

    var canScan: Bool { self == .full || self == .limited }
}

nonisolated enum NotificationAccess: Equatable, Sendable {
    case notDetermined, granted, denied

    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .authorized, .provisional, .ephemeral: self = .granted
        case .denied: self = .denied
        case .notDetermined: self = .notDetermined
        @unknown default: self = .denied
        }
    }
}

nonisolated enum CalendarAccess: Equatable, Sendable {
    case notDetermined, granted, denied

    init(_ status: EKAuthorizationStatus) {
        switch status {
        case .fullAccess: self = .granted
        case .notDetermined: self = .notDetermined
        default: self = .denied
        }
    }
}

/// Photos, Calendar and Notifications permissions. Location lives in `LocationService`.
/// Nothing here is called at launch: Photos is asked for in onboarding, and the rest only from Settings.
@Observable
final class PermissionCenter {
    private(set) var photos = PermissionCenter.currentPhotoAccess()
    private(set) var calendar = PermissionCenter.currentCalendarAccess()
    private(set) var notifications: NotificationAccess = PermissionCenter.uitestNotifications ?? .notDetermined

    let eventStore = EKEventStore()
    /// Calendar accounts on the iPhone that could be Google (CalDAV, not iCloud). Needs calendar access.
    private(set) var calendarAccounts: [CalendarAccount] = []

    /// Re-reads every status. Call when the app becomes active (the user may have changed them in iOS Settings).
    func refresh() async {
        photos = Self.currentPhotoAccess()
        calendar = Self.currentCalendarAccess()
        refreshCalendarSources()
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notifications = NotificationAccess(settings.authorizationStatus)
        if let forced = Self.uitestNotifications { notifications = forced }
    }

    /// UI tests: iOS's notification prompt can't be answered reliably in cloned simulators, so
    /// `-uitest.notificationsGranted YES` treats notifications as allowed from launch, before the first
    /// `refresh()` finishes, and a request never shows the prompt. `-uitest.notificationsDenied YES` is the opposite.
    private static var uitestNotifications: NotificationAccess? {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "uitest.notificationsGranted") { return .granted }
        if UserDefaults.standard.bool(forKey: "uitest.notificationsDenied") { return .denied }
        #endif
        return nil
    }

    /// iOS's calendar access, or in debug builds what `-uitest.calendar granted|denied` says.
    private static func currentCalendarAccess() -> CalendarAccess {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "uitest.calendar") {
        case "granted": return .granted
        case "denied": return .denied
        default: break
        }
        #endif
        return CalendarAccess(EKEventStore.authorizationStatus(for: .event))
    }

    /// Shows the iOS Photos prompt.
    @discardableResult
    func requestPhotos() async -> PhotoAccess {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        photos = PhotoAccess(status)
        return photos
    }

    /// Re-checks which calendar accounts are on the iPhone, e.g. after a Google account was added in iOS Settings.
    func refreshCalendarSources() {
        guard calendar == .granted else { calendarAccounts = []; return }
        eventStore.refreshSourcesIfNecessary()
        calendarAccounts = CalendarSources.accounts(in: eventStore)
    }

    /// Asks for full access to events. Returns whether it was granted.
    @discardableResult
    func requestCalendar() async -> Bool {
        do {
            let granted = try await eventStore.requestFullAccessToEvents()
            calendar = granted ? .granted : .denied
            refreshCalendarSources()
            return granted
        } catch {
            calendar = .denied
            return false
        }
    }

    /// Shows the iOS notification prompt.
    @discardableResult
    func requestNotifications() async -> Bool {
        if let forced = Self.uitestNotifications { return forced == .granted }
        let granted = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        notifications = granted ? .granted : .denied
        return granted
    }

    /// The system limited-library picker, for users on "Selected photos".
    /// Opens only from an explicit tap ("Change selected photos"), never on its own.
    func presentLimitedLibraryPicker() {
        guard let controller = UIApplication.shared.topViewController else { return }
        #if DEBUG
        // UI tests can't put the Simulator on Limited access, so a stand-in alert shows where the picker would.
        if Self.uitestPhotoAccess != nil {
            let alert = UIAlertController(title: "uitest.limitedPicker", message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Close", style: .cancel))
            controller.present(alert, animated: false)
            return
        }
        #endif
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller)
    }

    /// iOS's photo access, or in debug builds the level named by `-uitest.photoAccess limited|full|none`.
    private static func currentPhotoAccess() -> PhotoAccess {
        #if DEBUG
        if let forced = uitestPhotoAccess { return forced }
        #endif
        return PhotoAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    #if DEBUG
    private static var uitestPhotoAccess: PhotoAccess? {
        switch UserDefaults.standard.string(forKey: "uitest.photoAccess") {
        case "limited": .limited
        case "full": .full
        case "none": PhotoAccess.none
        default: nil
        }
    }
    #endif
}

extension UIApplication {
    /// The view controller currently on top, for UIKit-only presentations.
    var topViewController: UIViewController? {
        let scene = connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? connectedScenes.first as? UIWindowScene
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    /// Closes any sheet over the tabs, so the tab behind it can be seen.
    func dismissSheets() {
        let scene = connectedScenes.compactMap { $0 as? UIWindowScene }.first
        scene?.keyWindow?.rootViewController?.dismiss(animated: true)
    }

    static var settingsURL: URL { URL(string: UIApplication.openSettingsURLString)! }
}

/// A calendar account on the iPhone, as the Google account picker lists it.
struct CalendarAccount: Identifiable, Hashable, Sendable {
    let id: String          // EKSource.sourceIdentifier
    let title: String       // the account's name in iOS, e.g. "Gmail", "Work" or an address
    let calendarTitles: [String]
    /// Signs that it's Google: the name says so, a calendar is named after an email address
    /// (Google's main calendar is), or a calendar is Google's "Holidays in …".
    let looksLikeGoogle: Bool
}

/// Splits the iPhone's calendars into Google and everything else ("Apple Calendar").
/// iOS syncs a Google account over CalDAV, but nothing in EventKit names the provider, and people rename
/// accounts ("Work", "Personal"). So the user picks which accounts are Google; exp. preselects the likely ones.
nonisolated enum CalendarSources {
    static func accounts(in store: EKEventStore) -> [CalendarAccount] {
        store.sources
            .filter { $0.sourceType == .calDAV && $0.title.lowercased() != "icloud" }
            .map { source in
                let titles = source.calendars(for: .event).map(\.title).sorted()
                return CalendarAccount(
                    id: source.sourceIdentifier,
                    title: source.title,
                    calendarTitles: titles,
                    looksLikeGoogle: looksLikeGoogle(title: source.title, calendarTitles: titles)
                )
            }
            .filter { !$0.calendarTitles.isEmpty }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static func looksLikeGoogle(title: String, calendarTitles: [String]) -> Bool {
        let name = title.lowercased()
        if name.contains("gmail") || name.contains("google") { return true }
        return calendarTitles.contains { calendar in
            calendar.hasPrefix("Holidays in ") || isEmailAddress(calendar)
        }
    }

    static func isEmailAddress(_ text: String) -> Bool {
        text.range(of: #"^[^@\s]+@[^@\s]+\.[A-Za-z]{2,}$"#, options: .regularExpression) != nil
    }

    /// The calendars the digests may read, or nil when neither source is on.
    static func calendars(in store: EKEventStore, apple: Bool, google: Bool, googleAccountIDs: Set<String>) -> [EKCalendar]? {
        guard apple || google else { return nil }
        return store.calendars(for: .event).filter { calendar in
            let isGoogle = calendar.source.map { googleAccountIDs.contains($0.sourceIdentifier) } ?? false
            return isGoogle ? google : apple
        }
    }
}
