import CoreLocation
import Foundation
import Photos

/// Where the photo library says you were, by time. A photo without location data (Camera location off,
/// a screenshot, a saved image) borrows the location of the geotagged photo taken closest in time,
/// within `window`. It never falls back to where the phone is now: a Toronto screenshot read while
/// travelling in India must not be matched to a place in India.
nonisolated struct PhotoLocationIndex: Sendable {
    /// How far apart in time a geotagged photo can be and still say where you were.
    static let window: TimeInterval = 6 * 60 * 60

    private let dates: [Date]
    private let coordinates: [CLLocationCoordinate2D]

    init(_ entries: [(date: Date, coordinate: CLLocationCoordinate2D)]) {
        let sorted = entries.sorted { $0.date < $1.date }
        dates = sorted.map(\.date)
        coordinates = sorted.map(\.coordinate)
    }

    var isEmpty: Bool { dates.isEmpty }

    /// The location of the geotagged photo nearest in time to `date`, if one is within the window.
    func location(near date: Date?) -> CLLocation? {
        guard let date, !dates.isEmpty else { return nil }
        // Binary search for the first entry at or after `date`.
        var low = 0, high = dates.count
        while low < high {
            let mid = (low + high) / 2
            if dates[mid] < date { low = mid + 1 } else { high = mid }
        }
        let candidates = [low - 1, low].filter { dates.indices.contains($0) }
        guard let best = candidates.min(by: { abs(dates[$0].timeIntervalSince(date)) < abs(dates[$1].timeIntervalSince(date)) }),
              abs(dates[best].timeIntervalSince(date)) <= Self.window
        else { return nil }
        return CLLocation(latitude: coordinates[best].latitude, longitude: coordinates[best].longitude)
    }

    /// Built from the assets being scanned. Only each geotagged photo's date and coordinate are kept, so even
    /// a large library costs a few hundred kilobytes.
    static func build(from assets: PHFetchResult<PHAsset>) -> PhotoLocationIndex {
        var entries: [(date: Date, coordinate: CLLocationCoordinate2D)] = []
        assets.enumerateObjects { asset, _, _ in
            guard let date = asset.creationDate, let location = asset.location else { return }
            entries.append((date, location.coordinate))
        }
        return PhotoLocationIndex(entries)
    }
}
