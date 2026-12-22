import Foundation

/// What to do with a shared item that couldn't be read. Outages and a rejected key aren't the item's fault, so
/// it stays queued without using a try; anything else uses one of `maxAttempts` tries before it's dropped.
nonisolated enum ShareImportPolicy {
    static let maxAttempts = ScanRetryPolicy.maxAttempts

    enum Decision: Equatable {
        /// Keep it and stop for now: the rest wait for the next launch or foreground.
        case keepAndStop
        /// Keep it with one more try used, and go on to the next item.
        case keepAndContinue(attempts: Int)
        /// Tried `maxAttempts` times: remove it.
        case drop
    }

    static func decide(_ failure: ScanFailure, previousAttempts: Int) -> Decision {
        switch failure {
        case .cancelled, .offline, .needsDownload, .transient, .keyRejected:
            return .keepAndStop
        case .counted:
            let attempts = previousAttempts + 1
            return attempts >= maxAttempts ? .drop : .keepAndContinue(attempts: attempts)
        }
    }
}

/// Failed tries per shared item, kept until the item is read or dropped.
nonisolated struct ShareAttempts {
    private let defaults: UserDefaults
    private static let key = "share.attempts"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func count(for id: UUID) -> Int {
        (defaults.dictionary(forKey: Self.key)?[id.uuidString] as? Int) ?? 0
    }

    func set(_ count: Int?, for id: UUID) {
        var all = defaults.dictionary(forKey: Self.key) ?? [:]
        all[id.uuidString] = count
        defaults.set(all, forKey: Self.key)
    }
}
