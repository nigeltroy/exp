import Foundation
import FoundationModels
import SwiftData
import Testing
@testable import Exp

/// A photo that fails to be read is tried again on later scans, an hour apart, up to three times in all.
@MainActor
struct ScanRetryTests {
    private let now = Date(timeIntervalSince1970: 1_780_000_000)

    @Test func readPhotosAreNotReadAgain() {
        #expect(!ScanRetryPolicy.shouldRead(isFinished: true, failedAttempts: 0))
        #expect(!ScanRetryPolicy.shouldRead(isFinished: true, failedAttempts: 2))
    }

    @Test(arguments: [1, 2])
    func failedPhotosAreRetriedAfterTheDelay(_ attempts: Int) {
        let justNow = now.addingTimeInterval(-60)
        let anHourAgo = now.addingTimeInterval(-ScanRetryPolicy.retryDelay)
        #expect(!ScanRetryPolicy.shouldRead(isFinished: false, failedAttempts: attempts, lastTried: justNow, now: now))
        #expect(ScanRetryPolicy.shouldRead(isFinished: false, failedAttempts: attempts, lastTried: anHourAgo, now: now))
    }

    @Test func failedPhotosStopAtThreeAttempts() {
        #expect(ScanRetryPolicy.maxAttempts == 3)
        #expect(!ScanRetryPolicy.shouldRead(isFinished: false, failedAttempts: 3, lastTried: .distantPast, now: now))
        #expect(!ScanRetryPolicy.shouldRead(isFinished: false, failedAttempts: 4, lastTried: .distantPast, now: now))
    }

    @Test func aPhotoThatFailsThreeTimesIsGivenUpOn() {
        let photo = ScannedPhoto(failedLocalIdentifier: "b", error: "timeout")
        #expect(!photo.isFinished && photo.failedAttempts == 1)
        #expect(photo.needsReading(now: photo.scannedAt.addingTimeInterval(ScanRetryPolicy.retryDelay)))
        photo.recordFailure("bad JSON")
        photo.recordFailure("bad JSON")
        #expect(photo.failedAttempts == 3)
        #expect(!photo.needsReading(now: photo.scannedAt.addingTimeInterval(10 * ScanRetryPolicy.retryDelay)))
        photo.recordSuccess(foundExperience: false)
        #expect(photo.isFinished && photo.lastError == nil && !photo.needsReading())
    }

    @Test func newReadRecordsAreSettled() {
        let photo = ScannedPhoto(localIdentifier: "a", foundExperience: true)
        #expect(photo.isFinished && photo.failedAttempts == 0 && !photo.needsReading())
    }
}

/// Outages and cancellations don't use up a photo's tries.
struct ScanFailureTests {
    @Test func cancellationIsNotCounted() {
        #expect(ScanFailure(CancellationError()) == .cancelled)
        #expect(ScanFailure(URLError(.cancelled)) == .cancelled)
    }

    @Test(arguments: [URLError.Code.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost])
    func beingOfflineIsAnOutage(_ code: URLError.Code) {
        #expect(ScanFailure(URLError(code)) == .transient)
        #expect(ScanFailure(NSError(domain: NSURLErrorDomain, code: code.rawValue)) == .transient)
    }

    @Test func providerOutagesAndRateLimitsAreNotCounted() {
        #expect(ScanFailure(ExtractionError.providerHTTP(status: 429, body: "")) == .transient)
        #expect(ScanFailure(ExtractionError.providerHTTP(status: 503, body: "")) == .transient)
        #expect(ScanFailure(LanguageModelError.timeout(.init(debugDescription: "timeout", metadata: [:]))) == .transient)
        #expect(ScanFailure(LanguageModelError.rateLimited(.init(resetDate: .now, debugDescription: "slow", metadata: [:]))) == .transient)
    }

    @Test func photoSpecificFailuresAreCounted() {
        #expect(ScanFailure(ExtractionError.badResponse("No text block")) == .counted)
        #expect(ScanFailure(ExtractionError.providerHTTP(status: 400, body: "")) == .counted)
        #expect(ScanFailure(NSError(domain: "PHPhotosErrorDomain", code: 3300)) == .counted)
    }
}

/// Three failures in a row are treated as an outage and dropped; a success confirms the ones before it.
struct FailureStreakTests {
    @Test func aSuccessConfirmsEarlierFailures() {
        var streak = FailureStreak()
        #expect(streak.failed("a", message: "x") == .pending)
        #expect(streak.failed("b", message: "x") == .pending)
        #expect(streak.takeConfirmed().map(\.localIdentifier) == ["a", "b"])
        #expect(streak.pending.isEmpty)
    }

    @Test func threeInARowIsAnOutageAndNothingIsCounted() {
        var streak = FailureStreak()
        _ = streak.failed("a", message: "x")
        _ = streak.failed("b", message: "x")
        #expect(streak.failed("c", message: "x") == .outage)
        #expect(streak.takeConfirmed().isEmpty)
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
        #expect(rows.first?.isFinished == true)
        #expect(rows.first?.failedAttempts == 0)
        #expect(rows.first?.needsReading() == false)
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
