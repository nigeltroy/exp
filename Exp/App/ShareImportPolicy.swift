import Foundation

/// A shared item's failed reads so far.
nonisolated struct ShareRecord: Codable, Equatable, Sendable {
    /// Failed tries. At `ScanRetryPolicy.maxAttempts` the item is no longer tried automatically.
    var tries = 0
    /// Times a transient error (timeout, rate limit, provider down) stopped importing on this item without a try.
    var stops = 0
    /// When the last try failed: the item waits `ScanRetryPolicy.retryDelay` before the next.
    var lastTried: Date?
    /// `AIProvider.rawValue` of the provider asked on the last failed read, for Couldn’t read's reason.
    var provider: String?
}

/// What to do with a shared item that couldn't be read. Being offline, a rejected key or a cancel isn't the item's
/// fault: it stays queued without using a try, however often. A transient error stops importing too, but on the
/// third stop it uses a try and importing moves on, so one item can't hold up the queue. Anything else uses a try.
/// Tries are an hour apart. After `maxAttempts` tries the item is kept but no longer tried automatically: the inbox
/// copy may be the only one, so it waits for the person to retry or delete it.
nonisolated enum ShareImportPolicy {
    static let maxAttempts = ScanRetryPolicy.maxAttempts
    static let maxStops = ScanRetryPolicy.maxInterruptions

    enum Decision: Equatable {
        /// Keep it and stop for now: the rest wait for the next launch or foreground.
        case keepAndStop
        /// Keep it with a try used, and go on to the next item.
        case keepAndContinue
        /// Tried `maxAttempts` times: keep it, stop trying it automatically, and go on to the next item.
        case giveUp
    }

    static func decide(_ failure: ScanFailure, record: inout ShareRecord, now: Date) -> Decision {
        switch failure {
        case .cancelled, .offline, .needsDownload, .keyRejected, .limitReached:
            return .keepAndStop
        case .transient:
            record.stops += 1
            guard record.stops >= maxStops else { return .keepAndStop }
            record.stops = 0
            return useTry(&record, now: now)
        case .counted:
            return useTry(&record, now: now)
        }
    }

    private static func useTry(_ record: inout ShareRecord, now: Date) -> Decision {
        record.tries += 1
        record.lastTried = now
        return record.tries >= maxAttempts ? .giveUp : .keepAndContinue
    }

    /// Fewer than `maxAttempts` tries, and none yet or the last at least `retryDelay` ago.
    static func mayTry(_ record: ShareRecord, now: Date) -> Bool {
        guard record.tries < maxAttempts else { return false }
        guard let lastTried = record.lastTried else { return true }
        return now.timeIntervalSince(lastTried) >= ScanRetryPolicy.retryDelay
    }
}

/// Where `ShareRecord`s are kept: UserDefaults in the app, a dictionary in tests.
nonisolated protocol ShareRecordStore {
    func record(for id: UUID) -> ShareRecord
    func set(_ record: ShareRecord?, for id: UUID)
}

nonisolated struct DefaultsShareRecordStore: ShareRecordStore {
    private let defaults: UserDefaults
    private static let key = "share.records"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func record(for id: UUID) -> ShareRecord {
        all()[id.uuidString] ?? ShareRecord()
    }

    func set(_ record: ShareRecord?, for id: UUID) {
        var records = all()
        records[id.uuidString] = record
        defaults.set(try? JSONEncoder().encode(records), forKey: Self.key)
    }

    /// Reset app: forgets every shared item's tries.
    static func removeAll(defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }

    private func all() -> [String: ShareRecord] {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: ShareRecord].self, from: $0) } ?? [:]
    }
}

/// The import loop, apart from the inbox and the pipeline so it can be tested.
enum ShareImportLoop {
    enum ReadError: Error {
        /// The model isn't ready: keep everything queued.
        case modelUnavailable
        /// `provider`: the provider that was asked, if any.
        case failed(ScanFailure, provider: String? = nil)
    }

    /// Items that may be tried now (callers count these for the Map's "importing" card).
    static func due<Item: Identifiable>(_ items: [Item], store: ShareRecordStore, now: Date = .now) -> [Item] where Item.ID == UUID {
        items.filter { ShareImportPolicy.mayTry(store.record(for: $0.id), now: now) }
    }

    /// Reads each item oldest first. `read` throws `ReadError`; `remove` takes an item out of the inbox.
    /// `onHandled` is called for every item this pass is done with (read, kept or skipped).
    static func run<Item: Identifiable>(
        _ items: [Item],
        store: ShareRecordStore,
        now: () -> Date = { .now },
        read: (Item) async throws -> Void,
        remove: (Item) -> Void,
        onHandled: () -> Void = {}
    ) async where Item.ID == UUID {
        for item in items {
            var record = store.record(for: item.id)
            // Failed less than an hour ago: leave it for later, and go on with the rest.
            guard ShareImportPolicy.mayTry(record, now: now()) else { onHandled(); continue }
            do {
                try await read(item)
                remove(item)
                store.set(nil, for: item.id)
            } catch ReadError.modelUnavailable {
                return
            } catch {
                let failure: ScanFailure
                if case ReadError.failed(let reason, let provider)? = error as? ReadError {
                    failure = reason
                    if let provider { record.provider = provider }
                } else {
                    failure = ScanFailure(error)
                }
                let decision = ShareImportPolicy.decide(failure, record: &record, now: now())
                switch decision {
                case .keepAndStop:
                    store.set(record, for: item.id)
                    return
                case .keepAndContinue, .giveUp:
                    // Never deleted on failure: given-up items wait for a manual retry or delete.
                    store.set(record, for: item.id)
                }
            }
            onHandled()
        }
    }

    /// Couldn’t read › Retry: reads one item now. Read, it leaves the inbox and its record; failed, it stays with
    /// its tries as they were (only the provider asked is updated). Returns whether it was read.
    static func retry<Item: Identifiable>(
        _ item: Item,
        store: ShareRecordStore,
        read: (Item) async throws -> Void,
        remove: (Item) -> Void
    ) async -> Bool where Item.ID == UUID {
        do {
            try await read(item)
            remove(item)
            store.set(nil, for: item.id)
            return true
        } catch {
            if case ReadError.failed(_, let provider?)? = error as? ReadError {
                var record = store.record(for: item.id)
                record.provider = provider
                store.set(record, for: item.id)
            }
            return false
        }
    }
}
