import Foundation
import FoundationModels

/// How often the automatic scan retries a photo that failed to be read.
nonisolated enum ScanRetryPolicy {
    /// Tries before the scanner gives up on a photo until the person asks to retry.
    static let maxAttempts = 3
    /// Wait after a failed try before the automatic scan tries that photo again.
    static let retryDelay: TimeInterval = 60 * 60

    static func shouldRead(isFinished: Bool, failedAttempts: Int, lastTried: Date = .distantPast, now: Date = .now) -> Bool {
        guard !isFinished, failedAttempts < maxAttempts else { return false }
        return failedAttempts == 0 || now.timeIntervalSince(lastTried) >= retryDelay
    }
}

/// Why reading a photo failed, as far as the retry limit is concerned.
nonisolated enum ScanFailure: Equatable {
    /// The scan was stopped (background time ran out, Photos turned off). Not the photo's fault.
    case cancelled
    /// Offline, rate limited, timed out or the provider is down: every photo would fail. Stop, don't count.
    case transient
    /// Something about this photo: counts as one of its tries.
    case counted

    init(_ error: any Error) {
        if error is CancellationError { self = .cancelled; return }
        if let failure = Self.network(error) { self = failure; return }
        if case let ExtractionError.providerHTTP(status, _) = error {
            self = status == 408 || status == 429 || status >= 500 ? .transient : .counted
            return
        }
        if let error = error as? LanguageModelError {
            switch error {
            case .rateLimited, .timeout: self = .transient
            default: self = .counted
            }
            return
        }
        self = .counted
    }

    private static func network(_ error: any Error) -> ScanFailure? {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return nil }
        switch URLError.Code(rawValue: nsError.code) {
        case .cancelled:
            return .cancelled
        case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost,
             .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff, .callIsActive:
            return .transient
        default:
            return .counted
        }
    }
}

/// Failures in a row during one run. Three in a row looks like an outage (offline iCloud, a provider down)
/// rather than three bad photos, so they're dropped instead of counted. A success, or the end of the run,
/// confirms the failures before it as the photos' own.
nonisolated struct FailureStreak {
    struct Failure: Equatable, Sendable {
        var localIdentifier: String
        var message: String
    }

    enum Verdict: Equatable {
        case pending
        case outage
    }

    static let outageLength = 3

    private(set) var pending: [Failure] = []

    mutating func failed(_ localIdentifier: String, message: String) -> Verdict {
        pending.append(Failure(localIdentifier: localIdentifier, message: message))
        guard pending.count >= Self.outageLength else { return .pending }
        pending.removeAll()
        return .outage
    }

    /// The failures to count now, after a success or at the end of the run.
    mutating func takeConfirmed() -> [Failure] {
        defer { pending.removeAll() }
        return pending
    }
}
