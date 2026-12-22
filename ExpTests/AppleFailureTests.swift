import Foundation
import Testing
@testable import Exp

/// How errors from Apple's on-device model affect the scan: skip the photo, try it later, or pause.
struct AppleFailureTests {
    @Test func unreadablePhotosAreSkipped() {
        #expect(AppleFailure.unreadable.action == .skipPhoto)
    }

    @Test func rateLimitsAndTimeoutsAreRetriedLater() {
        #expect(AppleFailure.transient.action == .retryLater)
    }

    @Test func missingAssetsPauseTheScan() {
        #expect(AppleFailure.modelUnavailable.action == .pauseScan)
    }

    @Test func unknownErrorsAreRetriedLaterAndPassedOn() {
        struct Other: Error {}
        #expect(AppleFailure(Other()) == .other)
        #expect(AppleFailure.other.action == .retryLater)
        #expect(AppleFailure.mapped(Other()) is Other)
    }
}
