import Foundation
import FoundationModels
import Photos
import SwiftData
import Testing
@testable import Exp

/// Checkpoints in a dictionary, for driving `ScanPass` over several runs.
struct DictionaryScanStore: ScanRecordStore {
    var rows: [String: PhotoRecord] = [:]
    func record(for localIdentifier: String) -> PhotoRecord? { rows[localIdentifier] }
    mutating func setRecord(_ record: PhotoRecord, for localIdentifier: String) { rows[localIdentifier] = record }
}

/// Runs `ScanPass` over `photos` the way `PhotoScanner.run` does, with each photo's outcome from `outcome`.
@MainActor
@discardableResult
func simulateRun(
    _ photos: [String],
    store: inout DictionaryScanStore,
    now: Date,
    cancelAfter: String? = nil,
    outcome: (String) -> PhotoOutcome
) -> ScanStop? {
    var pass = ScanPass(store: store)
    var stop: ScanStop?
    for photo in photos where pass.shouldRead(photo, now: now) {
        stop = pass.handle(photo, outcome(photo), cancelled: photo == cancelAfter, now: now)
        if stop != nil { break }
    }
    if stop == nil { stop = pass.finish(now: now) }
    store = pass.store
    return stop
}

/// A photo that fails to be read is tried again on later scans, an hour apart, up to three times in all.
@MainActor
struct ScanRetryTests {
    private let start = Date(timeIntervalSince1970: 1_780_000_000)
    private let hour = ScanRetryPolicy.retryDelay

    @Test func readPhotosAreNotReadAgain() {
        #expect(!ScanRetryPolicy.shouldRead(isFinished: true, failedAttempts: 0))
        #expect(!ScanRetryPolicy.shouldRead(isFinished: true, failedAttempts: 2))
    }

    @Test(arguments: [1, 2])
    func failedPhotosWaitBeforeTheNextTry(_ attempts: Int) {
        #expect(!ScanRetryPolicy.shouldRead(isFinished: false, failedAttempts: attempts, lastTried: start, now: start.addingTimeInterval(60)))
        #expect(ScanRetryPolicy.shouldRead(isFinished: false, failedAttempts: attempts, lastTried: start, now: start.addingTimeInterval(hour)))
    }

    @Test func aPhotoThatAlwaysFailsIsGivenUpOnAfterThreeTries() {
        var store = DictionaryScanStore()
        for run in 0..<6 {
            simulateRun(["good", "bad"], store: &store, now: start.addingTimeInterval(Double(run) * hour)) {
                $0 == "bad" ? .failed("bad JSON", .counted) : .read(found: true)
            }
        }
        #expect(store.rows["bad"]?.failedAttempts == 3)
        #expect(store.rows["bad"]?.needsReading(now: start.addingTimeInterval(100 * hour)) == false)
        #expect(store.rows["good"]?.isFinished == true)
    }

    @Test func aReadFinishedAsTheScanIsCancelledIsStillRecorded() {
        var store = DictionaryScanStore()
        let stop = simulateRun(["a", "b"], store: &store, now: start, cancelAfter: "a") { _ in .read(found: true) }
        #expect(stop == .cancelled)
        #expect(store.rows["a"]?.isFinished == true)
        #expect(store.rows["b"] == nil)
    }

    @Test func aFailureWhileCancellingIsNotCounted() {
        var store = DictionaryScanStore()
        let stop = simulateRun(["a"], store: &store, now: start, cancelAfter: "a") { _ in .failed("cancelled", .counted) }
        #expect(stop == .cancelled)
        #expect(store.rows["a"] == nil)
    }

    @Test func threeBadPhotosInARowDoNotHoldTheScanUpForever() {
        // New photos first: three that always fail, then one that reads.
        let photos = ["bad1", "bad2", "bad3", "good"]
        var store = DictionaryScanStore()
        var runs = 0
        while store.rows["good"]?.isFinished != true, runs < 10 {
            simulateRun(photos, store: &store, now: start.addingTimeInterval(Double(runs) * 600)) {
                $0 == "good" ? .read(found: true) : .failed("bad JSON", .counted)
            }
            runs += 1
        }
        // Two runs stop on them as a likely outage; the third counts their tries and moves on.
        #expect(runs == ScanRetryPolicy.maxInterruptions)
        #expect(store.rows["good"]?.isFinished == true)
        #expect(store.rows["bad1"]?.failedAttempts == 1)
    }

    @Test func aPhotoThatAlwaysTimesOutCountsATryAfterThreeStops() {
        var store = DictionaryScanStore()
        var stops: [ScanStop?] = []
        for run in 0..<3 {
            stops.append(simulateRun(["slow", "next"], store: &store, now: start.addingTimeInterval(Double(run) * 600)) {
                $0 == "slow" ? .failed("timed out", .transient(retryAfter: nil)) : .read(found: false)
            })
        }
        #expect(stops == [.paused(until: nil), .paused(until: nil), nil])
        #expect(store.rows["slow"]?.failedAttempts == 1)
        #expect(store.rows["next"]?.isFinished == true)
    }

    @Test func offlineICloudPhotosAmongLocalOnesUseNoTries() {
        // Local photos read; iCloud-only ones can't download while offline. PhotoKit wraps the URL error.
        let photos = ["local1", "cloud1", "local2", "cloud2", "local3"]
        let offline = NSError(domain: "CloudPhotoLibraryErrorDomain", code: 80,
                              userInfo: [NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: URLError.notConnectedToInternet.rawValue)])
        let flaky = NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.Code.networkError.rawValue)
        var store = DictionaryScanStore()
        var stops: [ScanStop?] = []
        for run in 0..<5 {
            stops.append(simulateRun(photos, store: &store, now: start.addingTimeInterval(Double(run) * hour)) {
                switch $0 {
                case "cloud1": .failed("offline", ScanFailure.imageLoad(offline))
                case "cloud2": .failed("network", ScanFailure.imageLoad(flaky))
                default: .read(found: false)
                }
            })
        }
        // Every run reads all the local photos and comes back later for the iCloud ones.
        #expect(stops.allSatisfy { $0 == .paused(until: nil) })
        #expect(store.rows["local3"]?.isFinished == true)
        #expect(store.rows["cloud1"] == nil)
        #expect(store.rows["cloud2"] == nil)
        // Back online, they're read and the run finishes.
        let last = simulateRun(photos, store: &store, now: start.addingTimeInterval(10 * hour)) { _ in .read(found: true) }
        #expect(last == nil)
        #expect(store.rows["cloud2"]?.isFinished == true)
    }

    @Test func aRejectedKeyStopsTheScanWithoutUsingTries() {
        var store = DictionaryScanStore()
        let stop = simulateRun(["a", "b"], store: &store, now: start) { _ in
            .failed("401", ScanFailure(ExtractionError.providerHTTP(status: 401, body: "")))
        }
        #expect(stop == .modelUnavailable)
        #expect(store.rows.isEmpty)
    }

    @Test func rateLimitsResumeAtTheResetTime() {
        var store = DictionaryScanStore()
        let reset = start.addingTimeInterval(120)
        let stop = simulateRun(["a"], store: &store, now: start) { _ in .failed("slow down", .transient(retryAfter: reset)) }
        #expect(stop == .paused(until: reset))
        #expect(store.rows["a"]?.failedAttempts == 0)
    }

    @Test func modelUnavailableRecordsNothing() {
        var store = DictionaryScanStore()
        let stop = simulateRun(["a"], store: &store, now: start) { _ in .modelUnavailable }
        #expect(stop == .modelUnavailable)
        #expect(store.rows.isEmpty)
    }
}

/// A paused scan starts again when something starts it, but automatic starts wait out a rate limit.
struct ScanResumeTests {
    private let now = Date(timeIntervalSince1970: 1_780_000_000)

    @Test func anOutagePauseEndsOnTheNextStart() {
        #expect(ScanResumePolicy.mayStart(requestedByPerson: false, rateLimitedUntil: nil, now: now))
    }

    @Test func automaticStartsWaitForTheRateLimitReset() {
        let reset = now.addingTimeInterval(300)
        #expect(!ScanResumePolicy.mayStart(requestedByPerson: false, rateLimitedUntil: reset, now: now))
        #expect(ScanResumePolicy.mayStart(requestedByPerson: false, rateLimitedUntil: reset, now: reset))
    }

    @Test func pausesGetLongerWhilePassesGetNowhere() {
        #expect(ScanRetryPolicy.pauseDelay(afterFruitlessPasses: 1) == 5 * 60)
        #expect(ScanRetryPolicy.pauseDelay(afterFruitlessPasses: 2) == 15 * 60)
        #expect(ScanRetryPolicy.pauseDelay(afterFruitlessPasses: 3) == 60 * 60)
        #expect(ScanRetryPolicy.pauseDelay(afterFruitlessPasses: 10) == 60 * 60)
    }

    @Test func aRetryThePersonAskedForNeverWaits() {
        #expect(ScanResumePolicy.mayStart(requestedByPerson: true, rateLimitedUntil: now.addingTimeInterval(300), now: now))
    }
}

/// Which errors are the photo's fault.
struct ScanFailureTests {
    @Test func networkTroubleLoadingAPhotoOnlySkipsIt() {
        let wrapped = NSError(domain: "CloudPhotoLibraryErrorDomain", code: 80,
                              userInfo: [NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: URLError.notConnectedToInternet.rawValue)])
        #expect(ScanFailure.imageLoad(wrapped) == .needsDownload)
        #expect(ScanFailure.imageLoad(NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.Code.networkError.rawValue)) == .needsDownload)
        #expect(ScanFailure.imageLoad(URLError(.timedOut)) == .needsDownload)
        #expect(ScanFailure.imageLoad(CancellationError()) == .cancelled)
        #expect(ScanFailure.imageLoad(NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.Code.invalidResource.rawValue)) == .counted)
    }

    @Test func aRejectedKeyIsNotThePhotosFault() {
        #expect(ScanFailure(ExtractionError.providerHTTP(status: 401, body: "")) == .keyRejected)
        #expect(ScanFailure(ExtractionError.providerHTTP(status: 403, body: "")) == .keyRejected)
        // Gemini's answer to a bad key.
        let gemini = #"{"error":{"code":400,"message":"API key not valid.","status":"INVALID_ARGUMENT","details":[{"reason":"API_KEY_INVALID"}]}}"#
        #expect(ScanFailure(ExtractionError.providerHTTP(status: 400, body: gemini)) == .keyRejected)
    }

    @Test func cancellationIsNotCounted() {
        #expect(ScanFailure(CancellationError()) == .cancelled)
        #expect(ScanFailure(URLError(.cancelled)) == .cancelled)
        #expect(ScanFailure(NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.Code.userCancelled.rawValue)) == .cancelled)
    }

    @Test func beingOfflineIsNotCounted() {
        #expect(ScanFailure(URLError(.notConnectedToInternet)) == .offline)
        #expect(ScanFailure(NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.Code.networkAccessRequired.rawValue)) == .needsDownload)
        #expect(ScanFailure(NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.Code.networkError.rawValue)) == .transient(retryAfter: nil))
    }

    @Test func underlyingErrorsAreChecked() {
        let wrapped = NSError(domain: "CloudPhotoLibraryErrorDomain", code: 80,
                              userInfo: [NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: URLError.notConnectedToInternet.rawValue)])
        #expect(ScanFailure(wrapped) == .offline)
    }

    @Test func providerOutagesAndRateLimitsPause() {
        #expect(ScanFailure(ExtractionError.providerHTTP(status: 429, body: "")) == .transient(retryAfter: nil))
        #expect(ScanFailure(ExtractionError.providerHTTP(status: 503, body: "")) == .transient(retryAfter: nil))
        #expect(ScanFailure(URLError(.timedOut)) == .transient(retryAfter: nil))
        #expect(ScanFailure(LanguageModelError.timeout(.init(debugDescription: "timeout", metadata: [:]))) == .transient(retryAfter: nil))
        let reset = Date(timeIntervalSince1970: 1_780_000_000)
        let limited = LanguageModelError.rateLimited(.init(resetDate: reset, debugDescription: "slow", metadata: [:]))
        #expect(ScanFailure(limited) == .transient(retryAfter: reset))
    }

    @Test func photoSpecificFailuresAreCounted() {
        #expect(ScanFailure(ExtractionError.badResponse("No text block")) == .counted)
        #expect(ScanFailure(ExtractionError.providerHTTP(status: 400, body: "")) == .counted)
        #expect(ScanFailure(NSError(domain: PHPhotosErrorDomain, code: PHPhotosError.Code.invalidResource.rawValue)) == .counted)
    }
}

/// A store written before the retry fields existed opens with the new model, and its rows count as read.
@MainActor
struct ScannedPhotoMigrationTests {
    @Test func oldRowsOpenAsRead() throws {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "scan-migration-\(UUID().uuidString)")
            .appendingPathExtension("store")
        defer { try? FileManager.default.removeItem(at: url) }

        do {
            let container = try ModelContainer(for: Schema([OldSchema.ScannedPhoto.self]),
                                               configurations: ModelConfiguration(url: url))
            container.mainContext.insert(OldSchema.ScannedPhoto(localIdentifier: "old", foundExperience: true))
            try container.mainContext.save()
        }

        let container = try ModelContainer(for: Schema([ScannedPhoto.self]), configurations: ModelConfiguration(url: url))
        let rows = try container.mainContext.fetch(FetchDescriptor<ScannedPhoto>())
        #expect(rows.count == 1)
        #expect(rows.first?.localIdentifier == "old")
        #expect(rows.first?.record.isFinished == true)
        #expect(rows.first?.record.failedAttempts == 0)
        #expect(rows.first?.record.needsReading(now: .now) == false)
    }
}

/// `ScannedPhoto` as it was before the retry fields, to write an old store.
enum OldSchema {
    @Model
    final class ScannedPhoto {
        @Attribute(.unique) var localIdentifier: String
        var scannedAt: Date
        var foundExperience: Bool

        init(localIdentifier: String, foundExperience: Bool) {
            self.localIdentifier = localIdentifier
            self.scannedAt = .now
            self.foundExperience = foundExperience
        }
    }
}
