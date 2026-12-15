import CoreLocation
import ExpCore
import Foundation
import UserNotifications

protocol ProximityMonitoringService: Sendable {
    func requestLocationAuthorization()
    func syncGeofences(_ targets: [GeofenceTarget])
}

protocol NotificationSchedulingService: Sendable {
    func requestNotificationAuthorization() async -> Bool
    func scheduleDailyMorningReminder(_ payload: DailyMorningReminderPayload?) async
    func scheduleWeeklyRoundup(_ digest: WeeklyRoundupDigest, weekday: Weekday, hour: Int, minute: Int) async
    func postProximityArrivalAlert(title: String, neighborhood: String?) async
}

/// Real CoreLocation geofence monitor synced dynamically with ReminderPlanner's capped target list.
final class CoreLocationProximityService: NSObject, ProximityMonitoringService, CLLocationManagerDelegate, @unchecked Sendable {
    private let manager = CLLocationManager()
    private let onLocationUpdate: @Sendable (GeoCoordinate) -> Void
    private let onRegionEntered: @Sendable (String) -> Void

    init(
        onLocationUpdate: @escaping @Sendable (GeoCoordinate) -> Void = { _ in },
        onRegionEntered: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.onLocationUpdate = onLocationUpdate
        self.onRegionEntered = onRegionEntered
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func requestLocationAuthorization() {
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    func syncGeofences(_ targets: [GeofenceTarget]) {
        guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }

        for region in manager.monitoredRegions where region.identifier.hasPrefix("exp.geofence.") {
            manager.stopMonitoring(for: region)
        }

        for target in targets.prefix(ReminderPlanner.maxManagedGeofences) {
            let center = CLLocationCoordinate2D(
                latitude: target.coordinate.latitude,
                longitude: target.coordinate.longitude
            )
            let radius = min(target.radiusMeters, manager.maximumRegionMonitoringDistance)
            let region = CLCircularRegion(center: center, radius: radius, identifier: target.id)
            region.notifyOnEntry = true
            region.notifyOnExit = false
            manager.startMonitoring(for: region)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        onLocationUpdate(GeoCoordinate(latitude: latest.coordinate.latitude, longitude: latest.coordinate.longitude))
    }

    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        onRegionEntered(region.identifier)
    }
}

/// Real Apple UserNotifications scheduler for daily morning date digests, weekly roundups, and proximity alerts.
struct UNNotificationScheduler: NotificationSchedulingService {
    func requestNotificationAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func scheduleDailyMorningReminder(_ payload: DailyMorningReminderPayload?) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["exp.daily.morning.digest"])
        guard let payload else { return }

        let content = UNMutableNotificationContent()
        content.title = payload.title
        content.body = payload.body
        content.sound = .default

        var dateComponents = DateComponents()
        dateComponents.hour = payload.hour
        dateComponents.minute = payload.minute

        let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: true)
        let request = UNNotificationRequest(identifier: payload.identifier, content: content, trigger: trigger)
        try? await center.add(request)
    }

    func scheduleWeeklyRoundup(_ digest: WeeklyRoundupDigest, weekday: Weekday, hour: Int, minute: Int) async {
        let center = UNUserNotificationCenter.current()
        let identifier = "exp.weekly.roundup"
        center.removePendingNotificationRequests(withIdentifiers: [identifier])

        let content = UNMutableNotificationContent()
        content.title = "Your Weekly exp Roundup"
        content.body = digest.plainTextSummary
        content.sound = .default

        var dateComponents = DateComponents()
        dateComponents.weekday = weekday.rawValue
        dateComponents.hour = hour
        dateComponents.minute = minute

        let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: true)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        try? await center.add(request)
    }

    func postProximityArrivalAlert(title: String, neighborhood: String?) async {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = "Nearby saved experience: \(title)"
        content.body = neighborhood.map { "You're near \(title) in \($0)." } ?? "You're right near \(title)."
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(
            identifier: "exp.proximity.\(UUID().uuidString)",
            content: content,
            trigger: trigger
        )
        try? await center.add(request)
    }
}

/// Deterministic mock proximity monitor for unit and E2E tests.
final class MockProximityMonitoringService: ProximityMonitoringService, @unchecked Sendable {
    private let lock = NSLock()
    private var syncedTargets: [GeofenceTarget] = []
    private(set) var authorizationRequested = false

    var latestTargets: [GeofenceTarget] {
        lock.lock()
        defer { lock.unlock() }
        return syncedTargets
    }

    func requestLocationAuthorization() {
        lock.lock()
        defer { lock.unlock() }
        authorizationRequested = true
    }

    func syncGeofences(_ targets: [GeofenceTarget]) {
        lock.lock()
        defer { lock.unlock() }
        syncedTargets = targets
    }
}

/// Deterministic mock notification scheduler for unit and E2E tests.
actor MockNotificationScheduler: NotificationSchedulingService {
    private(set) var latestDailyReminder: DailyMorningReminderPayload?
    private(set) var latestWeeklyDigest: WeeklyRoundupDigest?
    private(set) var proximityAlerts: [String] = []

    func requestNotificationAuthorization() async -> Bool { true }

    func scheduleDailyMorningReminder(_ payload: DailyMorningReminderPayload?) async {
        latestDailyReminder = payload
    }

    func scheduleWeeklyRoundup(_ digest: WeeklyRoundupDigest, weekday: Weekday, hour: Int, minute: Int) async {
        latestWeeklyDigest = digest
    }

    func postProximityArrivalAlert(title: String, neighborhood: String?) async {
        proximityAlerts.append(title)
    }
}
