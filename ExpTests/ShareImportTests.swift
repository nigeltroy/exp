import Foundation
import Testing
@testable import Exp

/// Shared items survive outages, can't hold up the queue, get 3 tries an hour apart, and are never deleted on failure.
@MainActor
struct ShareImportTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    struct Item: Identifiable { let id = UUID() }

    final class MemoryStore: ShareRecordStore {
        var records: [UUID: ShareRecord] = [:]
        func record(for id: UUID) -> ShareRecord { records[id] ?? ShareRecord() }
        func set(_ record: ShareRecord?, for id: UUID) { records[id] = record }
    }

    /// One pass over `items`: `outcome` gives each item's result (nil reads it). Returns what was read and removed.
    private func pass(_ items: [Item], store: MemoryStore, at now: Date,
                      outcome: (Item) -> ShareImportLoop.ReadError?) async -> (read: [UUID], removed: [UUID]) {
        var read: [UUID] = [], removed: [UUID] = []
        await ShareImportLoop.run(items, store: store, now: { now }, read: { item in
            if let error = outcome(item) { throw error }
            read.append(item.id)
        }, remove: { removed.append($0.id) })
        return (read, removed)
    }

    @Test(arguments: [ScanFailure.offline, .keyRejected, .cancelled, .needsDownload])
    func outagesNeverUseATry(_ failure: ScanFailure) async {
        let store = MemoryStore()
        let items = [Item(), Item()]
        for hour in 0..<10 {
            let result = await pass(items, store: store, at: start.addingTimeInterval(Double(hour) * 3600)) { _ in .failed(failure) }
            #expect(result.removed.isEmpty)
        }
        #expect(store.record(for: items[0].id).tries == 0)
        // Back online: both are read.
        let result = await pass(items, store: store, at: start.addingTimeInterval(11 * 3600)) { _ in nil }
        #expect(result.read == items.map(\.id))
    }

    @Test func theThirdTransientStopUsesATryAndMovesOn() async {
        let store = MemoryStore()
        let stuck = Item(), next = Item()
        let fail: (Item) -> ShareImportLoop.ReadError? = { $0.id == stuck.id ? .failed(.transient(retryAfter: nil)) : nil }

        var result = await pass([stuck, next], store: store, at: start, outcome: fail)
        #expect(result.read.isEmpty, "A transient error stops importing")
        result = await pass([stuck, next], store: store, at: start, outcome: fail)
        #expect(result.read.isEmpty)
        result = await pass([stuck, next], store: store, at: start, outcome: fail)
        #expect(result.read == [next.id], "The third stop uses a try and moves on")
        #expect(store.record(for: stuck.id).tries == 1)
        #expect(store.record(for: stuck.id).stops == 0)
    }

    @Test func triesAreAnHourApartAndTheRestStillRead() async {
        let store = MemoryStore()
        let bad = Item(), good = Item()
        let fail: (Item) -> ShareImportLoop.ReadError? = { $0.id == bad.id ? .failed(.counted) : nil }

        var result = await pass([bad, good], store: store, at: start, outcome: fail)
        #expect(result.read == [good.id])
        #expect(store.record(for: bad.id).tries == 1)

        // A foreground a minute later skips it without using a try.
        result = await pass([bad], store: store, at: start.addingTimeInterval(60), outcome: fail)
        #expect(store.record(for: bad.id).tries == 1)
        #expect(result.removed.isEmpty)

        result = await pass([bad], store: store, at: start.addingTimeInterval(3600), outcome: fail)
        #expect(store.record(for: bad.id).tries == 2)
        result = await pass([bad, good], store: store, at: start.addingTimeInterval(7200), outcome: fail)
        #expect(result.removed == [good.id], "The third failed try keeps the item in the inbox")
        #expect(store.record(for: bad.id).tries == 3)

        // Given up: later passes, however late, don't read it, but still read the others.
        let other = Item()
        var tried: [UUID] = []
        await ShareImportLoop.run([bad, other], store: store, now: { start.addingTimeInterval(30 * 86_400) },
                                  read: { tried.append($0.id) }, remove: { _ in })
        #expect(tried == [other.id])
        #expect(ShareImportLoop.due([bad, other], store: store, now: start.addingTimeInterval(30 * 86_400)).map(\.id) == [other.id])
    }

    @Test func aLongOutageNeverDeletesAShare() async {
        let store = MemoryStore()
        let item = Item()
        for minute in 0..<(48 * 60) where minute % 10 == 0 {
            let result = await pass([item], store: store, at: start.addingTimeInterval(Double(minute) * 60)) { _ in
                .failed(.transient(retryAfter: nil))
            }
            #expect(result.removed.isEmpty)
        }
        #expect(store.record(for: item.id).tries == 3)
    }

    @Test func aReadClearsTheRecord() async {
        let store = MemoryStore()
        let item = Item()
        _ = await pass([item], store: store, at: start) { _ in .failed(.counted) }
        let result = await pass([item], store: store, at: start.addingTimeInterval(3600)) { _ in nil }
        #expect(result.removed == [item.id], "Removed from the inbox once read")
        #expect(store.records[item.id] == nil)
    }

    @Test func modelUnavailableKeepsEverything() async {
        let store = MemoryStore()
        let items = [Item(), Item()]
        let result = await pass(items, store: store, at: start) { _ in .modelUnavailable }
        #expect(result.read.isEmpty && result.removed.isEmpty)
        #expect(store.records.isEmpty)
    }

    @Test func rejectedKeyComesFromA401() {
        var record = ShareRecord()
        let failure = ScanFailure(ExtractionError.providerHTTP(status: 401, body: ""))
        #expect(ShareImportPolicy.decide(failure, record: &record, now: start) == .keepAndStop)
        #expect(record == ShareRecord())
    }

    @Test func recordsSurviveRelaunch() {
        let defaults = UserDefaults(suiteName: "ShareImportTests.\(UUID().uuidString)")!
        let id = UUID()
        DefaultsShareRecordStore(defaults: defaults).set(ShareRecord(tries: 2, stops: 1, lastTried: start), for: id)
        #expect(DefaultsShareRecordStore(defaults: defaults).record(for: id) == ShareRecord(tries: 2, stops: 1, lastTried: start))
    }

    /// Couldn’t read › Retry: a failed retry keeps the item and its tries; a read one leaves the inbox.
    @Test func failedManualRetryKeepsTheShare() async {
        let store = MemoryStore()
        let item = Item()
        store.set(ShareRecord(tries: 3, stops: 0, lastTried: start), for: item.id)
        var removed: [UUID] = []
        let read = await ShareImportLoop.retry(item, store: store, read: { _ in
            throw ShareImportLoop.ReadError.failed(.counted, provider: "gemini")
        }, remove: { removed.append($0.id) })
        #expect(!read)
        #expect(removed.isEmpty)
        #expect(store.record(for: item.id).tries == 3)
        #expect(store.record(for: item.id).provider == "gemini")

        let again = await ShareImportLoop.retry(item, store: store, read: { _ in }, remove: { removed.append($0.id) })
        #expect(again)
        #expect(removed == [item.id])
        #expect(store.records[item.id] == nil)
    }

    @Test func resetForgetsEveryRecord() {
        let defaults = UserDefaults(suiteName: "share-reset-\(UUID())")!
        DefaultsShareRecordStore(defaults: defaults).set(ShareRecord(tries: 1), for: UUID())
        DefaultsShareRecordStore.removeAll(defaults: defaults)
        #expect(defaults.data(forKey: "share.records") == nil)
    }
}
