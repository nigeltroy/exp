import Foundation
import CoreLocation

/// Has iOS watch circles around saved places, and reports each arrival. `NearbyRules` decides which places, and
/// whether an arrival nudges.
/// Uses CLLocationManager region monitoring: `CLMonitor.init` hits an internal CoreLocation
/// assertion on iOS 27 (crash at launch), so the older, stable API is used instead.
/// iOS relaunches the app in the background for an arrival, with no window, so `start()` runs in `ExpApp.init`.
@MainActor
final class NearbyMonitor: NSObject, CLLocationManagerDelegate {
    nonisolated static let regionPrefix = "exp.nearby."

    private var manager: CLLocationManager?
    var onArrival: ((UUID) -> Void)?

    /// Starts listening for arrivals. Never shows a prompt.
    func start() {
        guard manager == nil else { return }
        let manager = CLLocationManager()
        manager.delegate = self
        self.manager = manager
    }

    /// Where iOS last saw the iPhone, also when exp. was only just launched in the background.
    var lastKnownLocation: CLLocation? { manager?.location }

    var watchedIDs: Set<UUID> { Set(watchedRegions.compactMap { Self.placeID($0) }) }

    private var watchedRegions: [CLRegion] {
        manager?.monitoredRegions.filter { $0.identifier.hasPrefix(Self.regionPrefix) } ?? []
    }

    /// Watches exactly these places, `radius` metres around each. Ones already watched the same way are left alone.
    func watch(_ places: [NearbyRules.Place], radius: CLLocationDistance) {
        guard let manager else { return }
        var wanted: [String: CLCircularRegion] = [:]
        if CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) {
            for place in places {
                let region = CLCircularRegion(center: place.location.coordinate,
                                              radius: min(radius, manager.maximumRegionMonitoringDistance),
                                              identifier: Self.regionPrefix + place.id.uuidString)
                region.notifyOnEntry = true
                region.notifyOnExit = false
                wanted[region.identifier] = region
            }
        }
        for region in watchedRegions {
            if let new = wanted[region.identifier], let old = region as? CLCircularRegion, old.radius == new.radius,
               old.center.latitude == new.center.latitude, old.center.longitude == new.center.longitude {
                wanted[region.identifier] = nil
            } else {
                manager.stopMonitoring(for: region)
            }
        }
        for region in wanted.values { manager.startMonitoring(for: region) }
    }

    nonisolated private static func placeID(_ region: CLRegion) -> UUID? {
        guard region.identifier.hasPrefix(regionPrefix) else { return nil }
        return UUID(uuidString: String(region.identifier.dropFirst(regionPrefix.count)))
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        guard let id = Self.placeID(region) else { return }
        Task { @MainActor in self.onArrival?(id) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: any Error) {
        // A region that can't be monitored is skipped; the rest keep working.
    }
}
