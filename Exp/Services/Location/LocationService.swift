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
}

/// Wraps CLLocationManager: authorization (When In Use, then Always later) and the current location.
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var authorizationContinuation: CheckedContinuation<LocationAccess, Never>?

    private(set) var access: LocationAccess = .notDetermined
    /// Precise Location is off in iOS Settings, so iOS can't watch places.
    private(set) var isApproximate = false
    private(set) var lastLocation: CLLocation?

    override init() {
        super.init()
        refresh()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 100
        #if DEBUG
        applyUITestLocation()
        #endif
    }

    #if DEBUG
    /// UI tests: `-uitest.here 43.66,-79.36` is where the iPhone is, and `-uitest.location ask|off|noFix` is a location
    /// that was never asked for, is off, or never arrives. `-uitest.locationAccess ask|denied|whileUsing|always|approximate`
    /// is only what iOS allows, for Settings › Notifications. The real one is then ignored.
    @ObservationIgnored private var isFaked = false

    private func applyUITestLocation() {
        let defaults = UserDefaults.standard
        let state = defaults.string(forKey: "uitest.location")
        let allowed = defaults.string(forKey: "uitest.locationAccess")
        guard uiTestHere != nil || state != nil || allowed != nil else { return }
        isFaked = true
        manager.delegate = nil
        isApproximate = allowed == "approximate"
        access = switch allowed ?? state {
        case "ask": .notDetermined
        case "off", "denied": .denied
        case "always", "approximate": .always
        default: .whenInUse
        }
        if state == nil { lastLocation = uiTestHere }
    }

    private var uiTestHere: CLLocation? {
        let here = UserDefaults.standard.string(forKey: "uitest.here")?.split(separator: ",").compactMap { Double($0) } ?? []
        return here.count == 2 ? CLLocation(latitude: here[0], longitude: here[1]) : nil
    }
    #endif

    /// Re-reads what iOS allows. Call when the app becomes active, as the person may have changed it in iOS Settings.
    func refresh() {
        #if DEBUG
        if isFaked { return }
        #endif
        access = LocationAccess(manager.authorizationStatus)
        isApproximate = manager.accuracyAuthorization == .reducedAccuracy
    }

    /// Shows iOS's location prompt, if it hasn't been answered. Resolves once the user answers.
    @discardableResult
    func requestWhenInUse() async -> LocationAccess {
        guard access == .notDetermined else { return access }
        #if DEBUG
        if isFaked {
            // Allowed when the test says where the iPhone is.
            lastLocation = uiTestHere
            access = lastLocation == nil ? .denied : .whenInUse
            return access
        }
        #endif
        return await withCheckedContinuation { continuation in
            authorizationContinuation = continuation
            manager.requestWhenInUseAuthorization()
        }
    }

    /// Asked straight after While Using when Nearby nudges is turned on, so nudges arrive with the app closed. iOS
    /// asks only once, and says nothing when the answer is to keep While Using.
    func requestAlways() {
        guard access == .whenInUse else { return }
        #if DEBUG
        if isFaked { return }
        #endif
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
            refresh()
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
