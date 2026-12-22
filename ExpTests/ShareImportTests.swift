import Foundation
import Testing
@testable import Exp

/// Shared items are kept through outages and a rejected key, and dropped after 3 real failures.
struct ShareImportTests {
    @Test(arguments: [ScanFailure.offline, .needsDownload, .transient(retryAfter: nil), .keyRejected, .cancelled])
    func outagesKeepTheItemWithoutATry(_ failure: ScanFailure) {
        #expect(ShareImportPolicy.decide(failure, previousAttempts: 2) == .keepAndStop)
    }

    @Test func realFailuresUseTriesThenDrop() {
        #expect(ShareImportPolicy.decide(.counted, previousAttempts: 0) == .keepAndContinue(attempts: 1))
        #expect(ShareImportPolicy.decide(.counted, previousAttempts: 1) == .keepAndContinue(attempts: 2))
        #expect(ShareImportPolicy.decide(.counted, previousAttempts: 2) == .drop)
    }

    @Test func rejectedKeyIsNotTheItemsFault() {
        let error = ExtractionError.providerHTTP(status: 401, body: "")
        #expect(ShareImportPolicy.decide(ScanFailure(error), previousAttempts: 0) == .keepAndStop)
    }

    @Test func attemptsAreRememberedAndCleared() {
        let attempts = ShareAttempts(defaults: UserDefaults(suiteName: "ShareImportTests.\(UUID().uuidString)")!)
        let id = UUID()
        #expect(attempts.count(for: id) == 0)
        attempts.set(2, for: id)
        #expect(attempts.count(for: id) == 2)
        attempts.set(nil, for: id)
        #expect(attempts.count(for: id) == 0)
    }
}
