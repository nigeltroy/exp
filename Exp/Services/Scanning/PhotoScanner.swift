import Foundation
import Observation
import Photos
import SwiftData
import UIKit
import CoreLocation

/// Works through the photo library newest to oldest, back to the chosen start date (Settings › How far back), skipping videos, in batches of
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
    /// Set when a retry is asked for mid-scan, so photos the run has already passed get read in another pass.
    @ObservationIgnored private var needsAnotherPass = false
    /// Wakes a paused scan (see `schedulePause`).
    @ObservationIgnored private var resumeTask: Task<Void, Never>?
    /// A rate limit's reset time: automatic starts wait until then.
    @ObservationIgnored private var rateLimitedUntil: Date?
    /// Passes in a row that ended paused without reading a photo, so offline iCloud photos aren't requested
    /// again every 5 minutes for as long as the app is open.
    @ObservationIgnored private var fruitlessPasses = 0
    /// The user's Photos source switch (Preferences.photosEnabled). Off means no scanning, even with access.
    @ObservationIgnored var isEnabled: () -> Bool = { true }
    /// Settings › Home location, for photos with no location of their own or borrowed.
    @ObservationIgnored var homeLocation: () -> CLLocation? = { nil }

    /// The oldest photo date to read (Preferences.scanStartDate).
    @ObservationIgnored var startDate: () -> Date = { ScanRange.default.startDate() }

    var progress: Double {
        guard totalCount > 0 else { return phase == .finished ? 1 : 0 }
        return min(1, Double(processedCount) / Double(totalCount))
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

    /// Starts (or resumes) a scan if photo access allows it. Safe to call repeatedly. A scan paused for an
    /// outage starts again at once, except that automatic starts wait out a rate limit's reset time.
    /// `requestedByPerson` is for starts the person asked for, such as retrying failed photos.
    func start(requestedByPerson: Bool = false) {
        let access = PhotoAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        guard access.canScan, isEnabled(), task == nil, let container, let pipeline else { return }
        guard ScanResumePolicy.mayStart(requestedByPerson: requestedByPerson, rateLimitedUntil: rateLimitedUntil, now: .now)
        else { return }
        resumeTask?.cancel()
        resumeTask = nil
        rateLimitedUntil = nil
        observeLibraryIfNeeded()

        task = Task { [weak self] in
            while let self, !Task.isCancelled {
                self.needsAnotherPass = false
                let stop = await self.run(container: container, pipeline: pipeline)
                if case .paused(let until) = stop {
                    // A retry asked for during this run goes ahead now rather than waiting out the pause.
                    if self.needsAnotherPass { continue }
                    self.schedulePause(until: until)
                    break
                }
                if !self.needsAnotherPass { break }
            }
            self?.task = nil
        }
    }

    /// After an outage (offline, rate limit, provider down, iCloud photos that couldn't download): the scan
    /// comes back by itself after the rate limit's reset time, or 5, 15 then 60 minutes, so it doesn't freeze while the app
    /// stays open. Anything that calls `start()` before then resumes it sooner (but not before a reset time).
    private func schedulePause(until: Date?) {
        rateLimitedUntil = until
        let resumeAt = until ?? .now.addingTimeInterval(ScanRetryPolicy.pauseDelay(afterFruitlessPasses: fruitlessPasses))
        resumeTask?.cancel()
        resumeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(30, resumeAt.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self else { return }
            self.rateLimitedUntil = nil
            self.start()
        }
    }

    /// Stops after the current photo (background time running out, or access revoked).
    func cancel() async {
        resumeTask?.cancel()
        resumeTask = nil
        task?.cancel()
        await task?.value
    }

    /// Photos handled per batch. Only this many `PHAsset`s and checkpoint rows are held at once.
    nonisolated static let batchSize = 50

    /// One pass over the library. Returns why it stopped early, or nil when it reached the end.
    private func run(container: ModelContainer, pipeline: ExperiencePipeline) async -> ScanStop? {
        let context = container.mainContext
        // A lazy fetch result: PhotoKit faults assets in as they're asked for, so a large library isn't
        // loaded into memory up front.
        let assets = Self.fetchAssets(since: ScanStartPolicy.startDate(chosen: startDate(), access: PhotoAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite))))
        // Where you were when each photo was taken, from the photos that know (dates and coordinates only).
        let locations = PhotoLocationIndex.build(from: assets)

        refreshFailedCount()
        totalCount = assets.count
        // Photos settled on earlier runs. Rows for photos now outside the date range are counted too, so
        // this can run slightly ahead; `progress` is capped at 1 and the count is set exactly at the end.
        let settledBefore = min(Self.settledCount(in: context), assets.count)
        processedCount = settledBefore
        foundCount = 0
        phase = .scanning

        var pass = ScanPass(store: SwiftDataScanStore(context: context))
        var stop: ScanStop?
        var offset = 0
        batches: while offset < assets.count {
            // Lets the UI and other work run between batches, even when a batch is all already-read photos.
            await Task.yield()
            if Task.isCancelled { stop = .cancelled; break }
            let end = min(offset + Self.batchSize, assets.count)
            let batch = assets.objects(at: IndexSet(integersIn: offset..<end))
            offset = end
            pass.store.prefetch(batch.map(\.localIdentifier))

            for asset in batch {
                if Task.isCancelled { stop = .cancelled; break batches }
                // Read already, given up on, or failed too recently to try again yet.
                guard pass.shouldRead(asset.localIdentifier, now: .now) else { continue }
                currentDate = asset.creationDate

                let outcome = await read(asset, locations: locations, pipeline: pipeline, context: context)
                stop = pass.handle(asset.localIdentifier, outcome, cancelled: Task.isCancelled, now: .now)
                try? context.save()
                processedCount = settledBefore + pass.processed
                foundCount = pass.found
                if stop != nil { break batches }
            }
        }

        if stop == nil {
            stop = pass.finish(now: .now)
            currentDate = nil
            // iCloud photos skipped for now aren't done: they keep the bar short of the end and the scan comes
            // back for them (`finish` returns a pause).
            processedCount = assets.count - pendingRetryCount(in: context, limitedTo: assets.count) - pass.skippedForDownload
            phase = stop == nil ? .finished : .idle
        } else if stop == .modelUnavailable {
            phase = .modelUnavailable
        } else {
            phase = .idle
        }
        try? context.save()
        refreshFailedCount()
        fruitlessPasses = pass.processed > 0 ? 0 : fruitlessPasses + 1
        return stop
    }

    private func read(_ asset: PHAsset, locations: PhotoLocationIndex, pipeline: ExperiencePipeline, context: ModelContext) async -> PhotoOutcome {
        let (image, loadError) = await Self.loadImage(for: asset)
        guard let image else {
            // iCloud download failed (often offline) or the photo can't be decoded.
            return .failed("The photo couldn't be loaded" + (loadError.map { ": \($0)" } ?? ""),
                           loadError.map { ScanFailure.imageLoad($0) } ?? .counted)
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
            return .failed(String(describing: error), ScanFailure(error))
        }
    }

    /// Rows that won't be read again automatically: read, or failed `maxAttempts` times.
    private static func settledCount(in context: ModelContext) -> Int {
        let limit = ScanRetryPolicy.maxAttempts
        let descriptor = FetchDescriptor<ScannedPhoto>(predicate: #Predicate { $0.isFinished || $0.failedAttempts >= limit })
        return (try? context.fetchCount(descriptor)) ?? 0
    }

    /// Failed photos still due another automatic try, so the finished bar doesn't claim them.
    private func pendingRetryCount(in context: ModelContext, limitedTo total: Int) -> Int {
        let limit = ScanRetryPolicy.maxAttempts
        let descriptor = FetchDescriptor<ScannedPhoto>(predicate: #Predicate { !$0.isFinished && $0.failedAttempts < limit })
        return min((try? context.fetchCount(descriptor)) ?? 0, total)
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
            record.interruptions = 0
            record.scannedAt = .distantPast  // No waiting: the person asked for it.
        }
        try? context.save()
        refreshFailedCount()
        startOrQueuePass()
    }

    /// The person asked for photos the running pass didn't fetch (Retry, going further back): a running scan does
    /// another pass when it ends, else a scan starts now.
    func startOrQueuePass() {
        if ScanStartPolicy.action(isRunning: task != nil) == .anotherPass { needsAnotherPass = true }
        else { start(requestedByPerson: true) }
    }


    /// Images since `since`, newest first, as a lazy fetch result. Limited access returns only the
    /// user's selection.
    nonisolated static func fetchAssets(since: Date) -> PHFetchResult<PHAsset> {
        PHAsset.fetchAssets(with: .image, options: fetchOptions(since: since))
    }

    /// How many photos a scan back to `since` covers, for the How far back estimates.
    /// Nil when exp. can't read the library (or access isn't decided, when a fetch could bring up the iOS prompt).
    nonisolated static func photoCount(since: Date) -> Int? {
        guard PhotoAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite)).canScan else { return nil }
        return fetchAssets(since: since).count
    }

    /// The oldest photo exp. can read, for "All photos".
    nonisolated static func oldestPhotoDate() -> Date? {
        guard PhotoAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite)).canScan else { return nil }
        let options = fetchOptions(since: .distantPast)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.fetchLimit = 1
        return PHAsset.fetchAssets(with: .image, options: options).firstObject?.creationDate
    }

    private nonisolated static func fetchOptions(since: Date) -> PHFetchOptions {
        let options = PHFetchOptions()
        if since > .distantPast {
            options.predicate = NSPredicate(format: "creationDate >= %@", since as NSDate)
        }
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.includeHiddenAssets = false
        return options
    }

    /// The photo at up to 1600 px, downloading it from iCloud if needed, or the error PhotoKit gave.
    private nonisolated static func loadImage(for asset: PHAsset) async -> (UIImage?, NSError?) {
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
            ) { image, info in
                // With .highQualityFormat the handler is called exactly once.
                continuation.resume(returning: (image, info?[PHImageErrorKey] as? NSError))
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

/// `ScanPass`'s checkpoints in SwiftData. Rows are fetched a batch at a time (`prefetch`) and cached only for
/// that batch, plus any row looked up on its own (a streak can reach back into the previous batch).
@MainActor
struct SwiftDataScanStore: ScanRecordStore {
    let context: ModelContext
    private var rows: [String: ScannedPhoto] = [:]
    /// IDs of the current batch: a missing row among these means no row, without asking the store again.
    private var prefetched: Set<String> = []

    init(context: ModelContext) {
        self.context = context
    }

    /// Loads one batch's rows and forgets the previous batch's.
    mutating func prefetch(_ identifiers: [String]) {
        rows = Self.fetch(identifiers, in: context)
        prefetched = Set(identifiers)
    }

    func record(for localIdentifier: String) -> PhotoRecord? {
        row(for: localIdentifier)?.record
    }

    mutating func setRecord(_ record: PhotoRecord, for localIdentifier: String) {
        if let row = row(for: localIdentifier) {
            row.record = record
        } else {
            let row = ScannedPhoto(localIdentifier: localIdentifier, record: record)
            context.insert(row)
            rows[localIdentifier] = row
        }
    }

    private func row(for localIdentifier: String) -> ScannedPhoto? {
        if let row = rows[localIdentifier] { return row }
        if prefetched.contains(localIdentifier) { return nil }
        return Self.fetch([localIdentifier], in: context)[localIdentifier]
    }

    private static func fetch(_ identifiers: [String], in context: ModelContext) -> [String: ScannedPhoto] {
        guard !identifiers.isEmpty else { return [:] }
        let descriptor = FetchDescriptor<ScannedPhoto>(predicate: #Predicate { identifiers.contains($0.localIdentifier) })
        let found = (try? context.fetch(descriptor)) ?? []
        return Dictionary(found.map { ($0.localIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

