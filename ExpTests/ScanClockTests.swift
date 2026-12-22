import Foundation
import SwiftData
import Testing
@testable import Exp

/// The scan card's time left, and the Couldn't read wording.
@MainActor
struct ScanClockTests {
    @Test func waitsForTwentyPhotosBeforeEstimating() {
        var clock = ScanClock()
        for _ in 0..<19 { clock.record(2) }
        #expect(clock.label(remaining: 100) == "Working out time left")
        clock.record(2)
        #expect(clock.label(remaining: 100) == "About 3 min left")
    }

    @Test func usesOnlyTheLastTwentyPhotos() {
        var clock = ScanClock()
        for _ in 0..<20 { clock.record(60) }
        for _ in 0..<20 { clock.record(3) }
        #expect(clock.secondsLeft(remaining: 10) == 30)
    }

    @Test func resetStartsOver() {
        var clock = ScanClock()
        for _ in 0..<20 { clock.record(1) }
        clock.reset()
        #expect(clock.secondsLeft(remaining: 10) == nil)
    }

    nonisolated static let labelCases: [(Double, String)] = [
        (30, "Almost done"),
        (4 * 60, "About 4 min left"),
        (10 * 60, "About 10 min left"),
        (23 * 60, "About 25 min left"),
        (59 * 60, "About 55 min left"),
        (61 * 60, "About 1 hr left"),
        (150 * 60, "About 3 hr left"),
    ]

    @Test(arguments: labelCases)
    func labels(_ pair: (Double, String)) {
        #expect(ScanClock.label(seconds: pair.0) == pair.1)
    }

    @Test func retryToast() {
        #expect(FailedPhotosView.toastText([]) == "Read. Nothing to add.")
        #expect(FailedPhotosView.toastText(["Hay"]) == "Found 1 experience: Hay")
    }

    @Test func failedCounts() {
        #expect(FailedCount.label(photos: 1, shares: 0) == "1 photo")
        #expect(FailedCount.label(photos: 3, shares: 0) == "3 photos")
        #expect(FailedCount.label(photos: 3, shares: 1) == "4 items")
        #expect(FailedCount.label(photos: 0, shares: 1) == "1 item")
    }

    @Test func failureReasons() {
        let photo = ScannedPhoto(localIdentifier: "A", record: PhotoRecord())
        photo.lastError = ScannedPhoto.loadFailurePrefix + ": offline"
        #expect(photo.failureReason(fallback: .claude) == "Couldn’t download it from iCloud")
        photo.lastError = "providerHTTP(status: 500)"
        #expect(photo.failureReason(fallback: .claude) == "Claude didn’t answer")
        photo.failedProvider = AIProvider.gemini.rawValue
        #expect(photo.failureReason(fallback: .claude) == "Gemini didn’t answer", "Names the provider that was asked")
    }

    @Test func sharedItemKinds() {
        let photo = ShareInbox.Item(id: UUID(), createdAt: .now, imageFile: "a.jpg", text: nil, url: URL(string: "https://x.co"))
        let link = ShareInbox.Item(id: UUID(), createdAt: .now, imageFile: nil, text: "hi", url: URL(string: "https://x.co"))
        let text = ShareInbox.Item(id: UUID(), createdAt: .now, imageFile: nil, text: "Hay, 140 Ossington", url: nil)
        #expect(ShareInbox.kind(photo) == .photo)
        #expect(ShareInbox.kind(link) == .link)
        #expect(ShareInbox.kind(text) == .text)
    }

    /// A failed manual retry keeps the photo in Couldn’t read, tries unchanged; a read one leaves it.
    @Test func manualRetryKeepsAFailedPhoto() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var record = PhotoRecord(isFinished: false, failedAttempts: ScanRetryPolicy.maxAttempts, lastError: "old")
        ManualRetryPolicy.apply(.failed("providerHTTP(status: 500)", .counted), to: &record, now: now)
        #expect(!record.isFinished)
        #expect(record.failedAttempts == ScanRetryPolicy.maxAttempts)
        #expect(record.lastError == "providerHTTP(status: 500)")
        #expect(!record.needsReading(now: now.addingTimeInterval(30 * 86_400)), "The scan still doesn't pick it")
        ManualRetryPolicy.apply(.read(found: true), to: &record, now: now)
        #expect(record.isFinished && record.foundExperience && record.lastError == nil)
    }

    /// Retry with Selected photos (or no access) keeps a row whose photo it can't see.
    @Test func retryWithLimitedAccessKeepsTheRow() {
        #expect(ManualRetryPolicy.dropsRowForMissingPhoto(access: .full))
        #expect(!ManualRetryPolicy.dropsRowForMissingPhoto(access: .limited))
        #expect(!ManualRetryPolicy.dropsRowForMissingPhoto(access: .none))
        #expect(!ManualRetryPolicy.dropsRowForMissingPhoto(access: .notDetermined))
    }

    /// iCloud-only photos never get a row, so their provider isn't kept waiting for one.
    @Test func needsDownloadIsNotNoted() {
        #expect(!ManualRetryPolicy.notesProvider(for: .needsDownload))
        #expect(!ManualRetryPolicy.notesProvider(for: .offline))
        #expect(ManualRetryPolicy.notesProvider(for: .counted))
        #expect(ManualRetryPolicy.notesProvider(for: .transient(retryAfter: nil)))
    }

    /// A dismissed card stays dismissed when photos and shares load at different moments.
    @Test func dismissedCardStaysDismissedWhenCountsArriveSeparately() {
        var notice = FailedNoticeState()
        notice.dismiss(photos: 3, shares: 2)
        // Launch: photos load first; shares aren't loaded yet (0 on screen, nil here).
        notice.lower(photos: 3, shares: nil)
        #expect(!notice.shows(photos: 3, shares: 0))
        notice.lower(photos: 3, shares: 2)
        #expect(!notice.shows(photos: 3, shares: 2), "The same failures don't bring it back")
        #expect(notice.shows(photos: 3, shares: 3), "A new failed share does")
        // A retry brings photos down to 1; a new failure after that shows the card.
        notice.lower(photos: 1, shares: 2)
        #expect(notice.shows(photos: 2, shares: 2))
    }

    /// Deleted photos leave Couldn’t read, but only full access can tell a photo is gone.
    @Test func deletedPhotosLeaveTheList() {
        let ids = ["A", "B", "C"]
        let library: Set<String> = ["A", "C"]
        #expect(ManualRetryPolicy.gone(ids, access: .full) { library.contains($0) } == ["B"])
        #expect(ManualRetryPolicy.gone(ids, access: .limited) { library.contains($0) }.isEmpty)
        #expect(ManualRetryPolicy.gone(ids, access: .none) { library.contains($0) }.isEmpty)
    }
}
