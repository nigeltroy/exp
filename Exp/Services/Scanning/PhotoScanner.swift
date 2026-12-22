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
    /// False until the failed count is first read at launch: the Map card waits for it.
    private(set) var hasLoadedFailedCount = false
    /// Times recent photos, for "About 25 min left".
    private(set) var clock = ScanClock()
    /// The person asked for this scan (going further back, Retry all, a rescan), so the Map shows its card
    /// even when there are experiences already.
    private(set) var isPersonRequested = false
    /// Photos in Settings › Couldn't read being tried again right now.
    private(set) var retrying: Set<String> = []
    /// The provider that turned the key down; the Map says so until a photo is read or the provider changes.
    private(set) var keyRejectedProvider: AIProvider?
    /// Paid reading is paused at the monthly limit until this date (or a higher limit).
    private(set) var limitPausedUntil: Date?
    /// The total spend when this scan started, for "≈ $0.42 so far".
    private(set) var spendAtScanStart = 0.0
    /// Rescanning photos already read (Settings › Rescan photos): the Map says "Rescanning your photos".
    private(set) var isRescanning = false
    /// The provider reading photos now (Preferences.aiProvider).
    @ObservationIgnored var provider: () -> AIProvider = { .apple }
    /// When the month's limit stops paid reading, else nil (UsageLedger.pausedUntil).
    @ObservationIgnored var limitReachedUntil: () -> Date? = { nil }
    /// Everything spent so far (UsageLedger.totalSpend).
    @ObservationIgnored var totalSpend: () -> Double = { 0 }

    @ObservationIgnored private var task: Task<Void, Never>?
    /// Every Retry asked for, each waiting for the one before (one photo at a time). Each removes itself when done.
    @ObservationIgnored private var retryTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var lastRetryTask: Task<Void, Never>?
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
        isPersonRequested = requestedByPerson

        task = Task { [weak self] in
            while let self, !Task.isCancelled {
                self.needsAnotherPass = false
                let stop = await self.run(container: container, pipeline: pipeline)
                if case .limitReached(let until) = stop {
                    // Automatic starts wait for the new month; raising the limit starts it at once.
                    self.rateLimitedUntil = until
                    break
                }
                if case .paused(let until) = stop {
                    // A retry asked for during this run goes ahead now rather than waiting out the pause.
                    if self.needsAnotherPass { continue }
                    self.schedulePause(until: until)
                    break
                }
                if !self.needsAnotherPass { break }
            }
            self?.task = nil
            self?.isPersonRequested = false
            self?.isRescanning = false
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

    /// Shared items hit the same stops as photos: the Map says so even when no photo is waiting.
    func noteShareStop(_ failure: ScanFailure, provider: AIProvider) {
        switch failure {
        case .keyRejected: keyRejectedProvider = provider
        case .limitReached(let until): limitPausedUntil = until
        default: break
        }
    }

    /// A shared item was read: the key works and paid reading isn't paused.
    func noteShareRead() {
        keyRejectedProvider = nil
        limitPausedUntil = nil
    }

    /// Reset app: stops every Couldn’t read retry and waits for them, so nothing is saved after it.
    func cancelRetries() async {
        let tasks = Array(retryTasks.values)
        tasks.forEach { $0.cancel() }
        for task in tasks { await task.value }
        retryTasks = [:]
        lastRetryTask = nil
        retrying = []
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

        refreshFailedCount(prune: true)
        totalCount = assets.count
        // Photos settled on earlier runs. Rows for photos now outside the date range are counted too, so
        // this can run slightly ahead; `progress` is capped at 1 and the count is set exactly at the end.
        let settledBefore = min(Self.settledCount(in: context), assets.count)
        processedCount = settledBefore
        foundCount = 0
        clock.reset()
        spendAtScanStart = totalSpend()
        limitPausedUntil = nil
        phase = .scanning

        var pass = ScanPass(store: SwiftDataScanStore(context: context))
        var failedProviders: [String: String] = [:]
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
                if let until = limitReachedUntil() {
                    // Never paused with Apple: `limitReachedUntil` is nil for it.
                    limitPausedUntil = until
                    stop = .limitReached(until: until)
                    break batches
                }
                currentDate = asset.creationDate

                let started = Date.now
                let outcome = await read(asset, locations: locations, pipeline: pipeline, context: context).outcome
                if case .read = outcome {
                    clock.record(Date.now.timeIntervalSince(started))
                    keyRejectedProvider = nil
                }
                if case .failed(_, .keyRejected) = outcome { keyRejectedProvider = provider() }
                stop = pass.handle(asset.localIdentifier, outcome, cancelled: Task.isCancelled, now: .now)
                if case .limitReached(let until) = stop { limitPausedUntil = until }
                // A failure's row may be written a few photos later (`FailureStreak`): note who was asked until then.
                if case .failed(_, let failure) = outcome, ManualRetryPolicy.notesProvider(for: failure) {
                    failedProviders[asset.localIdentifier] = pipeline.activeProvider.rawValue
                }
                failedProviders = Self.noteProviders(failedProviders, in: context)
                try? context.save()
                processedCount = settledBefore + pass.processed
                foundCount = pass.found
                if stop != nil { break batches }
            }
        }

        if stop == nil {
            stop = pass.finish(now: .now)
            _ = Self.noteProviders(failedProviders, in: context)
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
        refreshFailedCount(prune: true)
        fruitlessPasses = pass.processed > 0 ? 0 : fruitlessPasses + 1
        return stop
    }

    /// A read's outcome, and the names of the experiences it added (for the retry toast).
    private struct ReadResult {
        var outcome: PhotoOutcome
        var newNames: [String] = []
    }

    private func read(_ asset: PHAsset, locations: PhotoLocationIndex, pipeline: ExperiencePipeline, context: ModelContext) async -> ReadResult {
        let (image, loadError) = await Self.loadImage(for: asset)
        guard let image else {
            // iCloud download failed (often offline) or the photo can't be decoded.
            return ReadResult(outcome: .failed(ScannedPhoto.loadFailurePrefix + (loadError.map { ": \($0)" } ?? ""),
                                               loadError.map { ScanFailure.imageLoad($0) } ?? .counted))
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
            // `hadFinds`, not `found`: a photo whose finds were all saved already isn't "nothing found".
            return ReadResult(outcome: .read(found: outcome.hadFinds), newNames: outcome.newExperiences.map(\.name))
        } catch ExtractionError.modelUnavailable {
            return ReadResult(outcome: .modelUnavailable)
        } catch {
            return ReadResult(outcome: .failed(String(describing: error), ScanFailure(error)))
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
    /// Pruning deletes rows, so it runs only when no scan holds a batch of them: at a run's start and end
    /// (`prune: true`), or when no scan is running.
    func refreshFailedCount(prune: Bool? = nil) {
        guard let context = container?.mainContext else { return }
        if prune ?? (task == nil) { pruneGoneFailedPhotos(in: context) }
        defer { hasLoadedFailedCount = true }
        let limit = ScanRetryPolicy.maxAttempts
        let descriptor = FetchDescriptor<ScannedPhoto>(predicate: #Predicate { !$0.isFinished && $0.failedAttempts >= limit })
        failedCount = (try? context.fetchCount(descriptor)) ?? 0
    }

    // MARK: Rescan

    enum RescanScope: Sendable {
        /// Photos read with nothing found.
        case nothingFound
        /// Every photo read.
        case all
    }

    /// Photos a rescan of this scope would read again: rows whose photo is still in the library (or visible
    /// with Selected photos), so the estimate and the progress bar only count what will be read.
    /// The library checks run off the main actor.
    func rescanCount(_ scope: RescanScope) async -> Int {
        guard let context = container?.mainContext else { return 0 }
        let identifiers = Self.rescanIdentifiers(scope, in: context)
        return await Task.detached {
            identifiers.chunked(by: Self.rescanBatch).reduce(0) { total, batch in
                total + RescanPolicy.resettable(batch, existing: Self.existing(batch)).count
            }
        }.value
    }

    /// Settings › Rescan photos: reads these photos again with the current provider. Experiences stay; new
    /// ones are added, repeats merge, and removed or deleted ones stay away (`RemovedFinds`). Never automatic.
    /// Rows are reset a batch at a time.
    func rescan(_ scope: RescanScope) async {
        guard let context = container?.mainContext else { return }
        await cancel()
        for batch in Self.rescanIdentifiers(scope, in: context).chunked(by: Self.rescanBatch) {
            let keep = Set(RescanPolicy.resettable(batch, existing: Self.existing(batch)))
            let descriptor = FetchDescriptor<ScannedPhoto>(predicate: #Predicate { batch.contains($0.localIdentifier) })
            for row in (try? context.fetch(descriptor)) ?? [] where keep.contains(row.localIdentifier) {
                row.isFinished = false
                row.failedAttempts = 0
                row.interruptions = 0
                row.lastError = nil
                row.scannedAt = .distantPast
            }
            try? context.save()
            await Task.yield()
        }
        // A scan may have started during the reset (foreground, library change, a new provider): it then reads
        // the reset rows in another pass.
        startOrQueuePass()
        isRescanning = task != nil
    }

    private nonisolated static let rescanBatch = 200

    /// The identifiers in a rescan's scope, read first so resetting rows can't shift a paged fetch.
    private static func rescanIdentifiers(_ scope: RescanScope, in context: ModelContext) -> [String] {
        var descriptor: FetchDescriptor<ScannedPhoto> = switch scope {
        case .nothingFound: FetchDescriptor(predicate: #Predicate { $0.isFinished && !$0.foundExperience })
        case .all: FetchDescriptor(predicate: #Predicate { $0.isFinished })
        }
        descriptor.propertiesToFetch = [\.localIdentifier]
        return ((try? context.fetch(descriptor)) ?? []).map(\.localIdentifier)
    }

    /// Photos deleted from the library leave Couldn’t read, so its count and its list agree.
    private func pruneGoneFailedPhotos(in context: ModelContext) {
        let limit = ScanRetryPolicy.maxAttempts
        let descriptor = FetchDescriptor<ScannedPhoto>(predicate: #Predicate { !$0.isFinished && $0.failedAttempts >= limit })
        let rows = (try? context.fetch(descriptor)) ?? []
        guard !rows.isEmpty else { return }
        let access = PhotoAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        let found = access == .full ? Self.existing(rows.map(\.localIdentifier)) : []
        let gone = Set(ManualRetryPolicy.gone(rows.map(\.localIdentifier), access: access) { found.contains($0) })
        guard !gone.isEmpty else { return }
        for row in rows where gone.contains(row.localIdentifier) { context.delete(row) }
        try? context.save()
    }

    /// Stores the provider asked on each failed row that exists now; returns the ones still waiting for a row.
    private static func noteProviders(_ providers: [String: String], in context: ModelContext) -> [String: String] {
        var waiting: [String: String] = [:]
        for (identifier, provider) in providers {
            guard let row = row(identifier, in: context) else { waiting[identifier] = provider; continue }
            if !row.isFinished { row.failedProvider = provider }
        }
        return waiting
    }

    /// Which of these photos are still in the library, in one fetch.
    private nonisolated static func existing(_ identifiers: [String]) -> Set<String> {
        guard PhotoAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite)).canScan else { return [] }
        var found = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil).enumerateObjects { asset, _, _ in
            found.insert(asset.localIdentifier)
        }
        return found
    }

    /// Settings › Couldn't read: photos tried `maxAttempts` times, newest first.
    func failedPhotos() -> [ScannedPhoto] {
        guard let context = container?.mainContext else { return [] }
        let limit = ScanRetryPolicy.maxAttempts
        let descriptor = FetchDescriptor<ScannedPhoto>(
            predicate: #Predicate { !$0.isFinished && $0.failedAttempts >= limit },
            sortBy: [SortDescriptor(\.scannedAt, order: .reverse)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    enum RetryResult: Equatable {
        /// Read; the names of the experiences it added (none when nothing was found or all were repeats).
        case read(newNames: [String])
        /// Failed again; the row stays with its new reason.
        case failed
    }

    /// Settings › Couldn't read: tries these photos again now, one at a time, whether or not a scan is
    /// running (the scan never picks them on its own). `onResult` is called after each.
    func retryNow(_ identifiers: [String], onResult: @escaping (String, RetryResult) -> Void) {
        let queued = identifiers.filter { !retrying.contains($0) }
        guard !queued.isEmpty, let container, let pipeline else { return }
        retrying.formUnion(queued)
        let previous = lastRetryTask
        let id = UUID()
        let task = Task { [weak self] in
            await previous?.value  // One retry at a time, in the order asked.
            defer { self?.retryTasks[id] = nil }
            for identifier in queued {
                guard let self, !Task.isCancelled else { return }
                let result = await self.retryOne(identifier, container: container, pipeline: pipeline)
                guard !Task.isCancelled else { return }
                self.retrying.remove(identifier)
                onResult(identifier, result)
            }
        }
        retryTasks[id] = task
        lastRetryTask = task
    }

    private func retryOne(_ identifier: String, container: ModelContainer, pipeline: ExperiencePipeline) async -> RetryResult {
        let context = container.mainContext
        guard Self.row(identifier, in: context) != nil else { return .failed }
        guard let asset = PhotoLibraryImages.asset(identifier) else {
            // Only full access proves it was deleted; with Selected photos or none it may still be there.
            if ManualRetryPolicy.dropsRowForMissingPhoto(access: PhotoAccess(PHPhotoLibrary.authorizationStatus(for: .readWrite))),
               let row = Self.row(identifier, in: context) {
                context.delete(row)
                try? context.save()
                refreshFailedCount()
            }
            return .failed
        }
        let result = await read(asset, locations: Self.locationsAround(asset), pipeline: pipeline, context: context)
        if Task.isCancelled { return .failed }
        // Fetched again: pruning or Reset may have deleted the row during the read.
        guard let row = Self.row(identifier, in: context) else { return .failed }
        ManualRetryPolicy.apply(result.outcome, to: &row.record, now: .now)
        if case .failed = result.outcome { row.failedProvider = pipeline.activeProvider.rawValue }
        try? context.save()
        refreshFailedCount()
        if case .read = result.outcome { return .read(newNames: result.newNames) }
        return .failed
    }

    /// Swipe › Skip: stop trying this photo; it counts as read with nothing found.
    func skipFailed(_ identifier: String) {
        guard let context = container?.mainContext, let row = Self.row(identifier, in: context) else { return }
        row.isFinished = true
        row.foundExperience = false
        row.lastError = nil
        row.scannedAt = .now
        try? context.save()
        refreshFailedCount()
    }

    /// Photos taken the day either side, to borrow a location from, as the scan would.
    private nonisolated static func locationsAround(_ asset: PHAsset) -> PhotoLocationIndex {
        let options = PHFetchOptions()
        if let date = asset.creationDate {
            options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate <= %@",
                                            date.addingTimeInterval(-86_400) as NSDate, date.addingTimeInterval(86_400) as NSDate)
        }
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return PhotoLocationIndex.build(from: PHAsset.fetchAssets(with: .image, options: options))
    }

    private static func row(_ identifier: String, in context: ModelContext) -> ScannedPhoto? {
        let descriptor = FetchDescriptor<ScannedPhoto>(predicate: #Predicate { $0.localIdentifier == identifier })
        return try? context.fetch(descriptor).first
    }

    /// The person asked for photos the running pass didn't fetch (Retry, going further back): a running scan does
    /// another pass when it ends, else a scan starts now.
    func startOrQueuePass() {
        if ScanStartPolicy.action(isRunning: task != nil) == .anotherPass {
            needsAnotherPass = true
            isPersonRequested = true  // The Map shows the scan card even with experiences saved.
        } else {
            start(requestedByPerson: true)
        }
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

#if DEBUG
extension PhotoScanner {
    /// UI tests (`-uitest.scanCard scanning|rescanning`): the Map's scan card mid-scan, with time left, without
    /// reading anything. 120 of 1,240 photos, now on March, 20 photos timed at 1.2 s.
    func seedScanningForUITests(rescanning: Bool = false) {
        phase = .scanning
        isRescanning = rescanning
        isPersonRequested = true
        totalCount = 1_240
        processedCount = 120
        currentDate = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 14))
        clock.reset()
        for _ in 0..<ScanClock.window { clock.record(1.2) }
    }
}
#endif

