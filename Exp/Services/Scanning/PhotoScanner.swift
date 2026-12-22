import Foundation
import Observation
import Photos
import SwiftData
import UIKit
import CoreLocation

/// Works through the photo library newest to oldest, back up to one year, skipping videos, in batches of
/// `batchSize` so memory stays flat however large the library is. With "Selected photos" it reads only the
/// user's selection. Progress survives relaunches because every photo tried is recorded as a `ScannedPhoto`;
/// one that fails is retried on later runs up to `ScanRetryPolicy.maxAttempts` times.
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
    /// Photos the automatic scan gave up on after `ScanRetryPolicy.maxAttempts` failures.
    private(set) var failedCount = 0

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

    /// Photos handled per batch. Only this many `PHAsset`s and checkpoint rows are held at once.
    nonisolated static let batchSize = 50

    private func run(container: ModelContainer, pipeline: ExperiencePipeline) async {
        let context = container.mainContext
        // A lazy fetch result: PhotoKit faults assets in as they're asked for, so a large library isn't
        // loaded into memory up front.
        let assets = Self.fetchAssets()
        // Where you were when each photo was taken, from the photos that know (dates and coordinates only).
        let locations = PhotoLocationIndex.build(from: assets)

        refreshFailedCount()
        totalCount = assets.count
        processedCount = 0
        foundCount = 0
        phase = .scanning

        var offset = 0
        batches: while offset < assets.count {
            let end = min(offset + Self.batchSize, assets.count)
            let batch = assets.objects(at: IndexSet(integersIn: offset..<end))
            offset = end

            let records = Self.records(for: batch.map(\.localIdentifier), in: context)

            for asset in batch {
                if Task.isCancelled { break batches }
                let record = records[asset.localIdentifier]
                // Read already, or failed `ScanRetryPolicy.maxAttempts` times: counted as done, not read again.
                if let record, !record.needsReading {
                    processedCount += 1
                    continue
                }
                currentDate = asset.creationDate

                switch await read(asset, locations: locations, pipeline: pipeline, context: context) {
                case .read(let found):
                    if let record {
                        record.recordSuccess(foundExperience: found)
                    } else {
                        context.insert(ScannedPhoto(localIdentifier: asset.localIdentifier, foundExperience: found))
                    }
                    if found { foundCount += 1 }
                case .failed(let message):
                    // Network, provider or decoding failure: counted, and retried on a later run until the limit.
                    if let record {
                        record.recordFailure(message)
                    } else {
                        context.insert(ScannedPhoto(failedLocalIdentifier: asset.localIdentifier, error: message))
                    }
                case .modelUnavailable:
                    // Not counted against the photo: it gets another go once the model is ready.
                    phase = .modelUnavailable
                    try? context.save()
                    return
                }
                try? context.save()
                processedCount += 1
            }
        }

        if !Task.isCancelled {
            phase = .finished
            currentDate = nil
        }
        refreshFailedCount()
    }

    private enum ReadResult {
        case read(found: Bool)
        case failed(String)
        case modelUnavailable
    }

    private func read(_ asset: PHAsset, locations: PhotoLocationIndex, pipeline: ExperiencePipeline, context: ModelContext) async -> ReadResult {
        guard let image = await Self.loadImage(for: asset) else {
            // iCloud download failed or the photo can't be decoded.
            return .failed("The photo couldn't be loaded")
        }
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
            return .read(found: outcome.found)
        } catch ExtractionError.modelUnavailable {
            return .modelUnavailable
        } catch {
            return .failed(String(describing: error))
        }
    }

    /// Checkpoint rows for one batch only, keyed by asset ID.
    private static func records(for identifiers: [String], in context: ModelContext) -> [String: ScannedPhoto] {
        let descriptor = FetchDescriptor<ScannedPhoto>(predicate: #Predicate { identifiers.contains($0.localIdentifier) })
        let rows = (try? context.fetch(descriptor)) ?? []
        return Dictionary(rows.map { ($0.localIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: Photos that failed

    /// The automatic scan stops trying a photo after `ScanRetryPolicy.maxAttempts` failures. These stay
    /// until the person retries them (the retry UI comes with the design for point 7).
    func refreshFailedCount() {
        guard let context = container?.mainContext else { return }
        let limit = ScanRetryPolicy.maxAttempts
        let descriptor = FetchDescriptor<ScannedPhoto>(predicate: #Predicate { !$0.isFinished && $0.failedAttempts >= limit })
        failedCount = (try? context.fetchCount(descriptor)) ?? 0
    }

    /// The person asked to try the failed photos again: clears their failure count and restarts the scan.
    /// Pass identifiers to retry only some of them.
    func retryFailed(_ identifiers: [String]? = nil) {
        guard let context = container?.mainContext else { return }
        let descriptor = FetchDescriptor<ScannedPhoto>(predicate: #Predicate { !$0.isFinished })
        for record in (try? context.fetch(descriptor)) ?? [] where identifiers?.contains(record.localIdentifier) ?? true {
            record.failedAttempts = 0
        }
        try? context.save()
        refreshFailedCount()
        start()
    }

    /// Images from the last 12 months, newest first, as a lazy fetch result. Limited access returns only the
    /// user's selection.
    nonisolated static func fetchAssets() -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        let since = Calendar.current.date(byAdding: lookback, to: .now) ?? .distantPast
        options.predicate = NSPredicate(format: "creationDate >= %@", since as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.includeHiddenAssets = false
        return PHAsset.fetchAssets(with: .image, options: options)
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
