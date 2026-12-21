import Foundation
import Observation
import Photos
import SwiftData
import UIKit
import CoreLocation

/// Works through the photo library newest to oldest, back up to one year, skipping videos.
/// With "Selected photos" it reads only the user's selection. Progress survives relaunches because every
/// photo read is recorded as a `ScannedPhoto`.
@Observable
final class PhotoScanner: NSObject, PHPhotoLibraryChangeObserver {
    enum Phase: Equatable {
        case idle
        case scanning
        case finished
        /// Apple Intelligence is off or not ready and no provider key is set.
        case modelUnavailable
    }

    private(set) var phase: Phase = .idle
    private(set) var totalCount = 0
    private(set) var processedCount = 0
    /// Creation date of the photo being read; drives "Now on March."
    private(set) var currentDate: Date?
    private(set) var foundCount = 0

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var container: ModelContainer?
    @ObservationIgnored private var pipeline: ExperiencePipeline?
    @ObservationIgnored private var locationProvider: () -> CLLocation? = { nil }
    @ObservationIgnored private var isObservingLibrary = false
    /// The user's Photos source switch (Preferences.photosEnabled). Off means no scanning, even with access.
    @ObservationIgnored var isEnabled: () -> Bool = { true }
    /// Settings › Home location, for photos with no location of their own or borrowed.
    @ObservationIgnored var homeLocation: () -> CLLocation? = { nil }

    nonisolated static let lookback = DateComponents(year: -1)

    var progress: Double {
        guard totalCount > 0 else { return phase == .finished ? 1 : 0 }
        return Double(processedCount) / Double(totalCount)
    }

    var isScanning: Bool { phase == .scanning }

    /// "March"
    var currentMonthName: String? {
        currentDate?.formatted(.dateTime.month(.wide))
    }

    func configure(container: ModelContainer, pipeline: ExperiencePipeline, location: @escaping () -> CLLocation?) {
        self.container = container
        self.pipeline = pipeline
        self.locationProvider = location
    }

    /// Starts (or resumes) a scan if photo access allows it. Safe to call repeatedly.
    func start() {
        let access = PhotoAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        guard access.canScan, isEnabled(), task == nil, let container, let pipeline else { return }
        observeLibraryIfNeeded()

        task = Task { [weak self] in
            await self?.run(container: container, pipeline: pipeline)
            self?.task = nil
        }
    }

    /// Stops after the current photo (background time running out, or access revoked).
    func cancel() async {
        task?.cancel()
        await task?.value
    }

    private func run(container: ModelContainer, pipeline: ExperiencePipeline) async {
        let context = container.mainContext
        let alreadyScanned = Set(((try? context.fetch(FetchDescriptor<ScannedPhoto>())) ?? []).map(\.localIdentifier))

        let assets = Self.fetchAssets()
        let pending = assets.filter { !alreadyScanned.contains($0.localIdentifier) }
        // Where you were when each photo was taken, from the photos that know.
        let locations = PhotoLocationIndex.build(from: assets)

        totalCount = assets.count
        processedCount = assets.count - pending.count
        foundCount = 0
        phase = .scanning

        for asset in pending {
            if Task.isCancelled { break }
            currentDate = asset.creationDate

            var found = false
            if let image = await Self.loadImage(for: asset) {
                do {
                    let outcome = try await pipeline.process(
                        image: image,
                        source: asset.mediaSubtypes.contains(.photoScreenshot) ? .screenshot : .photo,
                        assetID: asset.localIdentifier,
                        capturedAt: asset.creationDate,
                        // The photo's own location, else one borrowed from photos taken around the same
                        // time. Never the phone's current location: you may be somewhere else now.
                        assetLocation: asset.location ?? locations.location(near: asset.creationDate),
                        nearby: nil,
                        home: homeLocation(),
                        into: context
                    )
                    found = outcome.found
                } catch ExtractionError.modelUnavailable {
                    // Don't mark the photo as read: it gets another go once the model is ready.
                    phase = .modelUnavailable
                    return
                } catch {
                    // Network or decoding failure: leave unrecorded to retry next run.
                    continue
                }
            }
            context.insert(ScannedPhoto(localIdentifier: asset.localIdentifier, foundExperience: found))
            try? context.save()
            processedCount += 1
            if found { foundCount += 1 }
        }

        if !Task.isCancelled {
            phase = .finished
            currentDate = nil
        }
    }

    /// Images from the last 12 months, newest first. Limited access returns only the user's selection.
    nonisolated static func fetchAssets() -> [PHAsset] {
        let options = PHFetchOptions()
        let since = Calendar.current.date(byAdding: lookback, to: .now) ?? .distantPast
        options.predicate = NSPredicate(format: "creationDate >= %@", since as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.includeHiddenAssets = false
        let result = PHAsset.fetchAssets(with: .image, options: options)
        var assets: [PHAsset] = []
        assets.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in assets.append(asset) }
        return assets
    }

    /// Number of photos available to scan (shown as "Reading the 12 photos you picked").
    nonisolated static func availableCount() -> Int {
        let options = PHFetchOptions()
        let since = Calendar.current.date(byAdding: lookback, to: .now) ?? .distantPast
        options.predicate = NSPredicate(format: "creationDate >= %@", since as NSDate)
        return PHAsset.fetchAssets(with: .image, options: options).count
    }

    private nonisolated static func loadImage(for asset: PHAsset) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 1600, height: 1600),
                contentMode: .aspectFit,
                options: options
            ) { image, _ in
                // With .highQualityFormat the handler is called exactly once.
                continuation.resume(returning: image)
            }
        }
    }

    // MARK: New photos

    private func observeLibraryIfNeeded() {
        guard !isObservingLibrary else { return }
        PHPhotoLibrary.shared().register(self)
        isObservingLibrary = true
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        // New photos (or a changed limited selection): pick them up.
        Task { @MainActor [weak self] in
            guard let self, self.task == nil else { return }
            self.start()
        }
    }
}
