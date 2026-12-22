import Testing
@testable import Exp

/// A photo that fails to be read is tried again on later scans, but only up to three times in all.
@MainActor
struct ScanRetryTests {
    @Test func readPhotosAreNotReadAgain() {
        #expect(!ScanRetryPolicy.shouldRead(isFinished: true, failedAttempts: 0))
        #expect(!ScanRetryPolicy.shouldRead(isFinished: true, failedAttempts: 2))
    }

    @Test(arguments: [1, 2])
    func failedPhotosAreRetriedBelowTheLimit(_ attempts: Int) {
        #expect(ScanRetryPolicy.shouldRead(isFinished: false, failedAttempts: attempts))
    }

    @Test func failedPhotosStopAtThreeAttempts() {
        #expect(ScanRetryPolicy.maxAttempts == 3)
        #expect(!ScanRetryPolicy.shouldRead(isFinished: false, failedAttempts: 3))
        #expect(!ScanRetryPolicy.shouldRead(isFinished: false, failedAttempts: 4))
    }

    @Test func newRecordsStartAsReadOrAsOneFailure() {
        let read = ScannedPhoto(localIdentifier: "a", foundExperience: true)
        #expect(read.isFinished && read.failedAttempts == 0 && !read.needsReading)

        let failed = ScannedPhoto(failedLocalIdentifier: "b", error: "timeout")
        #expect(!failed.isFinished && failed.failedAttempts == 1 && failed.needsReading)
        failed.recordFailure("timeout")
        failed.recordFailure("timeout")
        #expect(failed.failedAttempts == 3 && !failed.needsReading)
        failed.recordSuccess(foundExperience: false)
        #expect(failed.isFinished && failed.lastError == nil)
    }
}
