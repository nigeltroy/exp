import Foundation
import FoundationModels
import Photos

/// How often the automatic scan retries a photo that failed to be read.
nonisolated enum ScanRetryPolicy {
    /// Tries before the scanner gives up on a photo until the person asks to retry.
    static let maxAttempts = 3
    /// Wait after a failed try before the automatic scan tries that photo again.
    static let retryDelay: TimeInterval = 60 * 60
    /// Times a run may stop on a photo (timeout, rate limit, an apparent outage) before that photo's failure
    /// counts as a try and the scan moves past it, so one stubborn photo can't hold the scan up for good.
    static let maxInterruptions = 3
    /// Waits before resuming after a run paused for an outage, when the error didn't say how long: longer each
    /// time in a row a pass gets nowhere (5, 15, then 60 minutes), back to the first after a photo is read.
    static let pauseDelays: [TimeInterval] = [5 * 60, 15 * 60, 60 * 60]

    static func pauseDelay(afterFruitlessPasses passes: Int) -> TimeInterval {
        pauseDelays[min(max(passes, 1), pauseDelays.count) - 1]
    }

    static func shouldRead(isFinished: Bool, failedAttempts: Int, lastTried: Date = .distantPast, now: Date = .now) -> Bool {
        guard !isFinished, failedAttempts < maxAttempts else { return false }
        return failedAttempts == 0 || now.timeIntervalSince(lastTried) >= retryDelay
    }
}

/// Why reading a photo failed, as far as the retry limit is concerned.
nonisolated enum ScanFailure: Equatable {
    /// The scan was stopped (background time ran out, Photos turned off). Not the photo's fault.
    case cancelled
    /// Clearly offline (no internet for the provider): every photo would fail. Stop, record nothing, resume later.
    case offline
    /// This photo is only in iCloud and can't be downloaded right now: skip it without recording anything, so
    /// the next run tries it again, and go on with the photos that are on the iPhone.
    case needsDownload
    /// Rate limited, timed out or the provider is down: stop and resume later. If a run keeps stopping on the
    /// same photo, it counts as a try (`ScanRetryPolicy.maxInterruptions`).
    case transient(retryAfter: Date?)
    /// The provider turned the key down (401, 403): every photo would fail. Stop like "model unavailable".
    case keyRejected
    /// The monthly limit was reached before sending: stop until this date, without using a try.
    case limitReached(until: Date)
    /// Something about this photo: counts as one of its tries.
    case counted

    init(_ error: any Error) {
        if error is CancellationError { self = .cancelled; return }
        if case let ExtractionError.limitReached(until) = error { self = .limitReached(until: until); return }
        if case let ExtractionError.providerHTTP(status, body) = error {
            if Self.isOutOfCredit(status: status, body: body) { self = .keyRejected; return }
            switch status {
            case 401, 403: self = .keyRejected
            // Gemini answers a bad key with 400 and the reason API_KEY_INVALID.
            case 400 where body.contains("API_KEY_INVALID"): self = .keyRejected
            case 408, 429, 500...: self = .transient(retryAfter: nil)
            default: self = .counted
            }
            return
        }
        if let error = error as? LanguageModelError {
            switch error {
            case .rateLimited(let info): self = .transient(retryAfter: info.resetDate)
            case .timeout: self = .transient(retryAfter: nil)
            default: self = .counted
            }
            return
        }
        // Foundation and PhotoKit errors, including one wrapped as another's underlying error.
        var nsError: NSError? = error as NSError
        while let current = nsError {
            if let failure = Self.classify(current) { self = failure; return }
            nsError = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        self = .counted
    }

    /// The account can't pay: retrying won't help, and Apple mustn't read the library instead. The Map's key card
    /// says "out of credit". 402 from any provider; Claude's 400 "credit balance is too low" or a spend limit
    /// reached; OpenAI's 429 insufficient_quota or credit_balance_exhausted; Gemini's depleted prepayment credits.
    /// A plain 429 stays a rate limit.
    static func isOutOfCredit(status: Int, body: String) -> Bool {
        if status == 402 { return true }
        guard status == 400 || status == 429 else { return false }
        let text = body.lowercased()
        let markers = ["credit balance is too low", "billing_error", "insufficient_quota", "credit_balance_exhausted",
                       "prepayment credits are depleted", "reached your specified api usage limits"]
        return markers.contains { text.contains($0) }
    }

    /// For an error loading the photo itself from PhotoKit: any network trouble means this one is only in
    /// iCloud and can't be downloaded now, so it's skipped for this run; the photos on the iPhone can still
    /// be read. `.offline` and `.transient` are kept for provider and model errors.
    static func imageLoad(_ error: any Error) -> ScanFailure {
        switch ScanFailure(error) {
        case .offline, .transient: .needsDownload
        case let other: other
        }
    }

    private static func classify(_ error: NSError) -> ScanFailure? {
        switch error.domain {
        case NSURLErrorDomain:
            switch URLError.Code(rawValue: error.code) {
            case .cancelled:
                return .cancelled
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
                return .offline
            case .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return .transient(retryAfter: nil)
            default:
                return nil
            }
        case PHPhotosErrorDomain:
            switch PHPhotosError.Code(rawValue: error.code) {
            case .userCancelled: return .cancelled
            case .networkAccessRequired: return .needsDownload
            case .networkError: return .transient(retryAfter: nil)
            default: return nil
            }
        default:
            return nil
        }
    }
}

/// Failures in a row during one run. Three in a row looks like an outage (offline iCloud, a provider down)
/// rather than three bad photos. A success, or the end of the run, confirms the failures before it as the
/// photos' own.
nonisolated struct FailureStreak {
    struct Failure: Equatable, Sendable {
        var localIdentifier: String
        var message: String
    }

    enum Verdict: Equatable {
        case pending
        /// The failures that made the outage, now taken out of the streak.
        case outage([Failure])
    }

    static let outageLength = 3

    private(set) var pending: [Failure] = []

    mutating func failed(_ localIdentifier: String, message: String) -> Verdict {
        pending.append(Failure(localIdentifier: localIdentifier, message: message))
        guard pending.count >= Self.outageLength else { return .pending }
        defer { pending.removeAll() }
        return .outage(pending)
    }

    /// The failures to count now, after a success or at the end of the run.
    mutating func takeConfirmed() -> [Failure] {
        defer { pending.removeAll() }
        return pending
    }
}

/// A photo's scan checkpoint as a value: what `ScanPass` reads and writes. `ScannedPhoto` stores it.
nonisolated struct PhotoRecord: Equatable, Sendable {
    var isFinished = false
    var foundExperience = false
    var failedAttempts = 0
    /// Runs that stopped on this photo without counting a try.
    var interruptions = 0
    var lastError: String?
    var scannedAt: Date = .distantPast

    func needsReading(now: Date) -> Bool {
        ScanRetryPolicy.shouldRead(isFinished: isFinished, failedAttempts: failedAttempts, lastTried: scannedAt, now: now)
    }
}

/// Where `ScanPass` keeps checkpoints: SwiftData in the app, a dictionary in tests.
protocol ScanRecordStore {
    func record(for localIdentifier: String) -> PhotoRecord?
    mutating func setRecord(_ record: PhotoRecord, for localIdentifier: String)
}

/// Couldn’t read › Retry on one photo, and pruning the list.
nonisolated enum ManualRetryPolicy {
    /// A manual retry's result on the photo's record. Read: finished. Failed: it stays in Couldn’t read with its
    /// tries as they were, so the scan still doesn't pick it on its own.
    static func apply(_ outcome: PhotoOutcome, to record: inout PhotoRecord, now: Date) {
        switch outcome {
        case .read(let found):
            record.isFinished = true
            record.foundExperience = found
            record.lastError = nil
            record.interruptions = 0
            record.scannedAt = now
        case .failed(_, .limitReached), .failed(_, .cancelled):
            break  // Nothing was asked: the photo stays as it was.
        case .failed(let message, _):
            record.lastError = message
            record.scannedAt = now
        case .modelUnavailable:
            record.lastError = "The model isn't available"
        }
    }

    /// Retry found no photo: only full access proves it was deleted (the row goes). Otherwise it stays, failed.
    static func dropsRowForMissingPhoto(access: PhotoAccess) -> Bool { access == .full }

    /// Failures worth naming a provider for. iCloud downloads (`.needsDownload`) never write a row, and a cancel
    /// or an outage isn't the provider's answer about this photo.
    static func notesProvider(for failure: ScanFailure) -> Bool {
        switch failure {
        case .counted, .transient: true
        default: false
        }
    }

    /// Rows whose photo was deleted from the library. Only full access can tell: with Selected photos (or none) a
    /// photo exp. can't see may still be there.
    static func gone(_ identifiers: [String], access: PhotoAccess, exists: (String) -> Bool) -> [String] {
        guard access == .full else { return [] }
        return identifiers.filter { !exists($0) }
    }
}

/// The Map's "<n> items couldn’t be read" card: dismissed counts for photos and for shares, so one that loads
/// later than the other can't make the whole total look new. A count lowers its dismissed mark only once loaded
/// (nil until then), so retries that bring it down let new failures show the card again.
nonisolated struct FailedNoticeState: Equatable {
    var photos = 0
    var shares = 0

    func shows(photos: Int, shares: Int) -> Bool { photos > self.photos || shares > self.shares }

    mutating func lower(photos: Int?, shares: Int?) {
        if let photos, photos < self.photos { self.photos = photos }
        if let shares, shares < self.shares { self.shares = shares }
    }

    mutating func dismiss(photos: Int, shares: Int) {
        self.photos = photos
        self.shares = shares
    }
}

/// Settings › Rescan photos.
nonisolated enum RescanPolicy {
    /// Only photos still in the library are read again; the rest would stay unfinished and keep the bar short.
    static func resettable(_ identifiers: [String], existing: Set<String>) -> [String] {
        identifiers.filter(existing.contains)
    }
}

extension Array {
    nonisolated func chunked(by size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

/// What one photo's read came to.
nonisolated enum PhotoOutcome: Equatable {
    case read(found: Bool)
    case failed(String, ScanFailure)
    case modelUnavailable
}

/// Why a run stopped before the end.
nonisolated enum ScanStop: Equatable {
    case cancelled
    case modelUnavailable
    /// An outage: resume at this time (or after `ScanRetryPolicy.pauseDelay` when nil).
    case paused(until: Date?)
    /// The provider turned the key down (401, 403): stop until the key works or the provider changes.
    case keyRejected
    /// This month's spend reached the limit: paid reading waits until this date or a higher limit.
    case limitReached(until: Date)
}

/// The decisions of one scan run, photo by photo, kept apart from PhotoKit so they can be tested over
/// several runs. `PhotoScanner.run` feeds it each photo's outcome and stops when it says so.
struct ScanPass<Store: ScanRecordStore> {
    var store: Store
    private(set) var streak = FailureStreak()
    /// Photos settled in this run (read, or a try counted).
    private(set) var processed = 0
    private(set) var found = 0
    /// iCloud-only photos skipped this run because they couldn't be downloaded.
    private(set) var skippedForDownload = 0

    init(store: Store) {
        self.store = store
    }

    /// Whether to read this photo now.
    func shouldRead(_ localIdentifier: String, now: Date) -> Bool {
        store.record(for: localIdentifier)?.needsReading(now: now) ?? true
    }

    /// Records one photo's outcome. Returns a reason to stop, or nil to go on to the next photo.
    /// `cancelled` is whether the scan was cancelled while the photo was being read.
    mutating func handle(_ localIdentifier: String, _ outcome: PhotoOutcome, cancelled: Bool, now: Date) -> ScanStop? {
        switch outcome {
        case .read(let found):
            // Saved by the pipeline already, so record it even if the scan was cancelled meanwhile; otherwise
            // the next run reads it again.
            confirmStreak(now: now)
            var record = store.record(for: localIdentifier) ?? PhotoRecord()
            record.isFinished = true
            record.foundExperience = found
            record.lastError = nil
            record.interruptions = 0
            record.scannedAt = now
            store.setRecord(record, for: localIdentifier)
            processed += 1
            if found { self.found += 1 }
            return cancelled ? .cancelled : nil

        case .modelUnavailable:
            // Not the photo's fault: it gets another go once the model is ready.
            return .modelUnavailable

        case .failed(let message, let kind):
            if cancelled { return .cancelled }
            switch kind {
            case .cancelled:
                return .cancelled
            case .offline:
                return .paused(until: nil)
            case .needsDownload:
                skippedForDownload += 1
                return nil
            case .keyRejected:
                return .keyRejected
            case .limitReached(let until):
                return .limitReached(until: until)
            case .transient(let retryAfter):
                if interrupt(localIdentifier, message: message, now: now) { return nil }
                return .paused(until: retryAfter)
            case .counted:
                guard case .outage(let failures) = streak.failed(localIdentifier, message: message) else { return nil }
                // Three in a row: probably an outage. Each photo gets an interruption instead of a try; any that
                // has now stopped too many runs counts a try. If all of them did, carry on past them.
                var allCounted = true
                for failure in failures where !interrupt(failure.localIdentifier, message: failure.message, now: now) {
                    allCounted = false
                }
                return allCounted ? nil : .paused(until: nil)
            }
        }
    }

    /// The run reached the end of the library: failures not part of an outage count now. Returns a pause when
    /// iCloud photos were skipped, so the scan comes back for them.
    mutating func finish(now: Date) -> ScanStop? {
        confirmStreak(now: now)
        return skippedForDownload > 0 ? .paused(until: nil) : nil
    }

    private mutating func confirmStreak(now: Date) {
        for failure in streak.takeConfirmed() {
            countFailure(failure.localIdentifier, message: failure.message, now: now)
        }
    }

    private mutating func countFailure(_ localIdentifier: String, message: String, now: Date) {
        var record = store.record(for: localIdentifier) ?? PhotoRecord()
        record.failedAttempts += 1
        record.interruptions = 0
        record.lastError = message
        record.scannedAt = now
        store.setRecord(record, for: localIdentifier)
        processed += 1
    }

    /// Notes that a run stopped on this photo. Returns true when that was one stop too many and the failure
    /// was counted as a try instead.
    private mutating func interrupt(_ localIdentifier: String, message: String, now: Date) -> Bool {
        var record = store.record(for: localIdentifier) ?? PhotoRecord()
        if record.interruptions + 1 >= ScanRetryPolicy.maxInterruptions {
            countFailure(localIdentifier, message: message, now: now)
            return true
        }
        record.interruptions += 1
        record.lastError = message
        store.setRecord(record, for: localIdentifier)
        return false
    }
}

/// When a scan that paused for an outage may start again.
nonisolated enum ScanResumePolicy {
    /// Automatic starts (launch, foreground, background task, new photos) wait out a rate limit's reset time;
    /// any other pause ends as soon as something starts the scan. A start the person asked for (retry) never
    /// waits.
    static func mayStart(requestedByPerson: Bool, rateLimitedUntil: Date?, now: Date) -> Bool {
        if requestedByPerson { return true }
        guard let rateLimitedUntil else { return true }
        return now >= rateLimitedUntil
    }
}

