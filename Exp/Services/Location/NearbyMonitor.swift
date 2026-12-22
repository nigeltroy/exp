import Foundation
import CoreLocation
import UserNotifications

/// Watches circles around the closest saved experiences and posts a nudge on arrival.
/// Uses CLLocationManager region monitoring: `CLMonitor.init` hits an internal CoreLocation
/// assertion on iOS 27 (crash at launch), so the older, stable API is used instead.
/// iOS relaunches the app for region events, so the monitor is re-created at every launch.
@MainActor
final class NearbyMonitor: NSObject, CLLocationManagerDelegate {
    nonisolated static let regionPrefix = "exp.nearby."
    /// iOS allows 20 monitored regions per app.
    static let maxRegions = 20
    static let radius: CLLocationDistance = 150

    struct Target: Sendable, Hashable {
        var id: String
        var name: String
        var summary: String
        var verb: String
        var openingHours: String?
        var latitude: Double
        var longitude: Double

        var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
    }

    private var manager: CLLocationManager?
    private var targets: [String: Target] = [:]
    /// Arrivals delivered before the targets were loaded (relaunch for a region event).
    private var pendingArrivals: [String] = []
    /// Called the first time a nudge is due while exp. only has When In Use access.
    var onFirstNudgeDue: (() -> Void)?

    /// Creates the location manager and starts listening. Call at launch.
    func start() async {
        guard manager == nil else { return }
        let manager = CLLocationManager()
        manager.delegate = self
        self.manager = manager
    }

    /// Replaces the watched regions with the closest `maxRegions` targets.
    func update(targets all: [Target], near location: CLLocation?, enabled: Bool) async {
        guard let manager else { return }
        let chosen: [Target]
        if enabled, CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) {
            let sorted = location.map { here in all.sorted { $0.location.distance(from: here) < $1.location.distance(from: here) } } ?? all
            chosen = Array(sorted.prefix(Self.maxRegions))
        } else {
            chosen = []
        }
        targets = Dictionary(uniqueKeysWithValues: chosen.map { ($0.id, $0) })

        let wanted = Set(chosen.map(\.id))
        let ours = manager.monitoredRegions.filter { $0.identifier.hasPrefix(Self.regionPrefix) }
        var current = Set<String>()
        for region in ours {
            let id = String(region.identifier.dropFirst(Self.regionPrefix.count))
            if wanted.contains(id) { current.insert(id) } else { manager.stopMonitoring(for: region) }
        }
        for target in chosen where !current.contains(target.id) {
            let region = CLCircularRegion(
                center: CLLocationCoordinate2D(latitude: target.latitude, longitude: target.longitude),
                radius: min(Self.radius, manager.maximumRegionMonitoringDistance),
                identifier: Self.regionPrefix + target.id
            )
            region.notifyOnEntry = true
            region.notifyOnExit = false
            manager.startMonitoring(for: region)
        }

        let pending = pendingArrivals
        pendingArrivals = []
        for id in pending { handleArrival(identifier: id) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        let identifier = region.identifier
        guard identifier.hasPrefix(Self.regionPrefix) else { return }
        let id = String(identifier.dropFirst(Self.regionPrefix.count))
        Task { @MainActor in
            if self.targets.isEmpty { self.pendingArrivals.append(id) } else { self.handleArrival(identifier: id) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: any Error) {
        // A region that can't be monitored is skipped; the rest keep working.
    }

    private func handleArrival(identifier: String) {
        guard let target = targets[identifier] else { return }
        let content = UNMutableNotificationContent()
        content.title = "Nearby"
        var body = "You're close to the \(target.summary.lowercased()) you \(target.verb): \(target.name)."
        if let hours = target.openingHours { body += " \(hours)." }
        content.body = body
        content.sound = .default
        content.threadIdentifier = "nearby"
        content.userInfo = ["experienceID": target.id]
        let request = UNNotificationRequest(identifier: "nearby.\(identifier).\(Int(Date.now.timeIntervalSince1970))", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
        onFirstNudgeDue?()
    }
}
