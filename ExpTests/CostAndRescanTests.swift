import Foundation
import SwiftData
import Testing
@testable import Exp

/// Review of cost display and rescan: rejected keys stop, the limit stops every request, finds are recorded
/// apart from new finds, removed finds stay away, and rescans only reset photos still in the library.
@MainActor
struct CostAndRescanTests {
    // 1. Only an error about this one request falls back to Apple. A rejected key, offline, a cancel and an
    //    outage stop with the chosen provider instead.
    @Test func onlyRequestErrorsFallBackToApple() {
        let badRequest = ExtractionError.providerHTTP(status: 400, body: "")
        #expect(ExperiencePipeline.fallsBackToApple(after: badRequest, from: .claude, appleAvailable: true))
        #expect(!ExperiencePipeline.fallsBackToApple(after: badRequest, from: .claude, appleAvailable: false))
        #expect(!ExperiencePipeline.fallsBackToApple(after: badRequest, from: .apple, appleAvailable: true))

        let stops: [any Error] = [
            ExtractionError.providerHTTP(status: 401, body: ""),
            ExtractionError.providerHTTP(status: 503, body: ""),
            ExtractionError.providerHTTP(status: 429, body: ""),
            URLError(.notConnectedToInternet),
            URLError(.cancelled),
            CancellationError(),
        ]
        for error in stops {
            #expect(!ExperiencePipeline.fallsBackToApple(after: error, from: .claude, appleAvailable: true), "\(error)")
        }
    }

    // 2. The limit, wherever the request comes from: the scan stops, a share waits without a try, Retry changes nothing.
    @Test func limitStopsEveryRequestWithoutUsingATry() {
        let until = Date(timeIntervalSince1970: 1_800_000_000)
        let failure = ScanFailure(ExtractionError.limitReached(until: until))
        #expect(failure == .limitReached(until: until))

        var share = ShareRecord(tries: 1)
        #expect(ShareImportPolicy.decide(failure, record: &share, now: until) == .keepAndStop)
        #expect(share.tries == 1)

        var photo = PhotoRecord(isFinished: false, failedAttempts: 3, lastError: "old")
        let before = photo
        ManualRetryPolicy.apply(.failed("limit", failure), to: &photo, now: until)
        #expect(photo == before)
    }

    // 3. A photo whose finds were all saved already had finds: "nothing found" mustn't read it again.
    @Test func repeatsCountAsFinds() {
        var outcome = ExperiencePipeline.Outcome()
        outcome.hadFinds = true
        outcome.finds = [.init(experience: Experience(name: "Hay", summary: "", category: .cafe, source: .photo), isDuplicate: true)]
        #expect(outcome.hadFinds)
        #expect(!outcome.found)
        #expect(outcome.newExperiences.isEmpty)
    }

    // 4. Removed or deleted finds stay away when the same photo is read again.
    @Test func removedFindsStayAway() {
        var list = RemovedFindList()
        list.add(RemovedFind(name: "Corduroy Lounge", photoIDs: ["A", "share-1"]))
        #expect(list.contains(name: "Corduroy Lounge", photoID: "A"))
        #expect(list.contains(name: "corduroy lounge", photoID: "share-1"))
        #expect(!list.contains(name: "Corduroy Lounge", photoID: "B"), "Another photo can still add it")
        #expect(!list.contains(name: "Hay", photoID: "A"), "Other finds in the same photo still come in")
        list.remove(RemovedFind(name: "Corduroy Lounge", photoIDs: ["A", "share-1"]))
        #expect(!list.contains(name: "Corduroy Lounge", photoID: "A"), "Undo forgets it")
    }

    @Test func removedFindsAreStored() {
        let store = RemovedFindStore(defaults: UserDefaults(suiteName: "removed-\(UUID())")!)
        store.remember(RemovedFind(name: "Hay", photoIDs: ["A"]))
        #expect(store.list.contains(name: "Hay", photoID: "A"))
        store.remember(RemovedFind(name: "Nothing", photoIDs: []))
        #expect(store.list.entries.count == 1, "A find with no photo can't come back from a rescan")
    }

    @Test func pausedCardCountsPhotosAndShares() {
        let tail = " left to read with Claude. exp. carries on January 1, or as soon as you raise the limit."
        #expect(UsageLedger.pausedBody(photos: 120, shares: 0, provider: .claude, resetLabel: "January 1") == "120 photos are" + tail)
        #expect(UsageLedger.pausedBody(photos: 0, shares: 1, provider: .claude, resetLabel: "January 1") == "1 shared item is" + tail)
        #expect(UsageLedger.pausedBody(photos: 0, shares: 2, provider: .claude, resetLabel: "January 1") == "2 shared items are" + tail)
        #expect(UsageLedger.pausedBody(photos: 120, shares: 1, provider: .claude, resetLabel: "January 1") == "120 photos and 1 shared item are" + tail)
    }

    /// An account out of credit stops like a rejected key: no retrying for good, no Apple reading instead.
    @Test(arguments: [
        (402, "{}"),
        (400, #"{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API."}}"#),
        (400, #"{"error":{"message":"You have reached your specified API usage limits."}}"#),
        (402, #"{"type":"error","error":{"type":"billing_error"}}"#),
        (429, #"{"error":{"type":"insufficient_quota","code":"insufficient_quota"}}"#),
        (429, #"{"error":{"code":"credit_balance_exhausted"}}"#),
        (429, #"{"error":{"status":"RESOURCE_EXHAUSTED","message":"Your prepayment credits are depleted."}}"#),
    ])
    func outOfCreditStopsLikeARejectedKey(_ status: Int, _ body: String) {
        #expect(ScanFailure(ExtractionError.providerHTTP(status: status, body: body)) == .keyRejected)
    }

    @Test func plainRateLimitStaysTransient() {
        let body = #"{"error":{"type":"rate_limit_error","message":"Rate limited"}}"#
        #expect(ScanFailure(ExtractionError.providerHTTP(status: 429, body: body)) == .transient(retryAfter: nil))
        #expect(ScanFailure(ExtractionError.providerHTTP(status: 400, body: "bad image")) == .counted)
    }

    /// A share stopped at the limit is read once the limit goes up: the stop used no try and set no wait.
    @Test func shareStoppedAtTheLimitIsReadAfterItGoesUp() async {
        final class Store: ShareRecordStore {
            var records: [UUID: ShareRecord] = [:]
            func record(for id: UUID) -> ShareRecord { records[id] ?? ShareRecord() }
            func set(_ record: ShareRecord?, for id: UUID) { records[id] = record }
        }
        struct Item: Identifiable { let id = UUID() }
        let store = Store()
        let item = Item()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var limitReached = true
        var removed: [UUID] = []
        let read: (Item) async throws -> Void = { _ in
            if limitReached { throw ShareImportLoop.ReadError.failed(.limitReached(until: now.addingTimeInterval(86_400))) }
        }
        await ShareImportLoop.run([item], store: store, now: { now }, read: read, remove: { removed.append($0.id) })
        #expect(removed.isEmpty)
        #expect(store.record(for: item.id).tries == 0)
        limitReached = false  // The person raised the limit: resumeReading imports again at once.
        #expect(ShareImportLoop.due([item], store: store, now: now).count == 1)
        await ShareImportLoop.run([item], store: store, now: { now }, read: read, remove: { removed.append($0.id) })
        #expect(removed == [item.id])
    }

    @Test func resetEmptiesALiveLedger() {
        let defaults = UserDefaults(suiteName: "ledger-reset-\(UUID())")!
        let ledger = UsageLedger(defaults: defaults)
        ledger.monthlyLimit = 20
        ledger.record(.claude, TokenUsage(inputTokens: 2_000, outputTokens: 100))
        ledger.reset()
        #expect(ledger.totalSpend == 0)
        #expect(!ledger.hasPaidUsage)
        #expect(ledger.monthlyLimit == UsageLedger.defaultLimit)
        ledger.record(.claude, TokenUsage(inputTokens: 1_000, outputTokens: 0))
        #expect(UsageLedger(defaults: defaults).sinceStart()[.claude]?.photos == 1, "Old totals aren't saved back")
    }

    // 6. Rescan resets only photos still in the library, in batches.
    @Test func rescanSkipsPhotosNoLongerInTheLibrary() {
        #expect(RescanPolicy.resettable(["A", "B", "C"], existing: ["A", "C"]) == ["A", "C"])
        let ids = (0..<450).map(String.init)
        #expect(ids.chunked(by: 200).map { $0.count } == [200, 200, 50])
    }

    // 5. How far back's alert.
    @Test func goBackMessage() {
        let apple = ScanEstimate.goBackMessage(photos: 100, provider: .apple, cost: 0, left: 5, limit: 5, resetLabel: "January 1")
        #expect(apple == "exp. reads about 100 more photos, newest first. That takes about 2 min, and it keeps going in the background.")
        let claude = ScanEstimate.goBackMessage(photos: 100, provider: .claude, cost: 1.2, left: 5, limit: 5, resetLabel: "January 1")
        #expect(claude.hasSuffix("That takes about 5 min, and it keeps going in the background. With Claude it costs about $1.20."))
        let over = ScanEstimate.goBackMessage(photos: 100, provider: .claude, cost: 6, left: 1.5, limit: 5, resetLabel: "January 1")
        #expect(over.hasSuffix("With Claude it costs about $6.00, more than the $1.50 left of your $5 monthly limit, so exp. pauses at the limit and carries on January 1."))
    }
}
