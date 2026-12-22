import Foundation
import FoundationModels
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

/// The real iOS 27 error values map to the right kind, so matching the wrong error type would fail here.
struct AppleFailureClassificationTests {
    @Test func contextSizeExceededIsUnreadable() {
        let error = LanguageModelError.contextSizeExceeded(
            .init(contextSize: 4096, tokenCount: 5000, debugDescription: "too long", metadata: [:]))
        #expect(AppleFailure(error) == .unreadable)
    }

    @Test func guardrailViolationIsUnreadable() {
        let error = LanguageModelError.guardrailViolation(.init(debugDescription: "guardrail", metadata: [:]))
        #expect(AppleFailure(error) == .unreadable)
    }

    @Test func timeoutIsTransient() {
        let error = LanguageModelError.timeout(.init(debugDescription: "timeout", metadata: [:]))
        #expect(AppleFailure(error) == .transient)
        #expect(AppleFailure.mapped(error) is LanguageModelError)
    }

    @Test func rateLimitIsTransient() {
        let error = LanguageModelError.rateLimited(.init(resetDate: .now, debugDescription: "slow down", metadata: [:]))
        #expect(AppleFailure(error) == .transient)
    }

    @Test func missingAssetsBecomeModelUnavailable() {
        let error = SystemLanguageModel.Error.assetsUnavailable(.init(debugDescription: "not downloaded"))
        #expect(AppleFailure(error) == .modelUnavailable)
        guard case .modelUnavailable? = AppleFailure.mapped(error) as? ExtractionError else {
            Issue.record("assetsUnavailable should map to ExtractionError.modelUnavailable")
            return
        }
    }
}
