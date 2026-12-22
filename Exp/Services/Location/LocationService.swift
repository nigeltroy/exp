import Foundation
import CoreLocation
import Observation

nonisolated enum LocationAccess: Equatable, Sendable {
    case notDetermined, whenInUse, always, denied

    init(_ status: CLAuthorizationStatus) {
        switch status {
        case .authorizedAlways: self = .always
        case .authorizedWhenInUse: self = .whenInUse
        case .notDetermined: self = .notDetermined
        default: self = .denied
        }
    }

    var isAuthorized: Bool { self == .whenInUse || self == .always }

    /// Subtitle on the Nearby nudges row.
    var settingsLabel: String {
        switch self {
        case .always: "Location: Always"
        case .whenInUse: "Location: While Using"
        case .denied: "Location: Off"
        case .notDetermined: "Location: Not set"
        }
    }
}

/// Wraps CLLocationManager: authorization (When In Use, then Always later) and the current location.
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var authorizationContinuation: CheckedContinuation<LocationAccess, Never>?

    private(set) var access: LocationAccess = .notDetermined
    private(set) var lastLocation: CLLocation?

    override init() {
        super.init()
        access = LocationAccess(manager.authorizationStatus)
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 100
    }

    /// "Allow location" on step 5. Resolves once the user answers.
    @discardableResult
    func requestWhenInUse() async -> LocationAccess {
        guard access == .notDetermined else { return access }
        return await withCheckedContinuation { continuation in
            authorizationContinuation = continuation
            manager.requestWhenInUseAuthorization()
        }
    }

    /// Asked the first time a nearby nudge is due, so nudges work with the app closed.
    func requestAlways() {
        guard access == .whenInUse else { return }
        manager.requestAlwaysAuthorization()
    }

    func startUpdating() {
        guard access.isAuthorized else { return }
        manager.startUpdatingLocation()
    }

    func stopUpdating() {
        manager.stopUpdatingLocation()
    }

    // MARK: CLLocationManagerDelegate
    // The manager is created on the main thread, so its callbacks arrive on the main thread.

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            access = LocationAccess(status)
            if status != .notDetermined, let continuation = authorizationContinuation {
                authorizationContinuation = nil
                continuation.resume(returning: access)
            }
            if access.isAuthorized { manager.startUpdatingLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        MainActor.assumeIsolated { lastLocation = location }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        // Location is best effort; the map and lists work without it.
    }
}
