import Foundation
import Testing
@testable import Exp

/// Prices, the monthly ledger and the limit.
@MainActor
struct UsageTests {
    private let december = ISO8601DateFormatter().date(from: "2026-12-22T12:00:00Z")!
    private let january = ISO8601DateFormatter().date(from: "2027-01-05T12:00:00Z")!

    private func makeLedger() -> UsageLedger {
        UsageLedger(defaults: UserDefaults(suiteName: "UsageTests.\(UUID().uuidString)")!)
    }

    @Test func pricesFollowTheListPrice() {
        let usage = TokenUsage(inputTokens: 1_000_000, outputTokens: 1_000_000)
        #expect(Pricing.cost(usage, provider: .claude) == 24)
        #expect(Pricing.cost(usage, provider: .openai, on: december) == 0.60)
        #expect(Pricing.cost(usage, provider: .gemini, on: december) == 4.5)
        #expect(Pricing.cost(usage, provider: .gemini, on: january) == 9)
        #expect(Pricing.cost(usage, provider: .apple) == 0)
    }

    @Test func recordsByMonthAndProvider() {
        let ledger = makeLedger()
        ledger.record(.claude, TokenUsage(inputTokens: 1_000, outputTokens: 500), now: december)
        ledger.record(.claude, TokenUsage(inputTokens: 1_000, outputTokens: 500), now: december)
        ledger.record(.apple, TokenUsage(inputTokens: 0, outputTokens: 0), now: january)
        #expect(ledger.thisMonth(now: december)[.claude]?.photos == 2)
        #expect(abs(ledger.spentThisMonth(now: december) - 0.028) < 0.000_001)
        #expect(ledger.spentThisMonth(now: january) == 0)
        #expect(ledger.sinceStart()[.claude]?.photos == 2)
        #expect(ledger.hasPaidUsage)
    }

    @Test func averagesOnceThereIsDataElseSeeds() {
        let ledger = makeLedger()
        #expect(ledger.costPerPhoto(.claude, now: december) == Pricing.seededCostPerPhoto(.claude, on: december))
        ledger.record(.claude, TokenUsage(inputTokens: 2_000, outputTokens: 0), now: december)
        #expect(abs(ledger.costPerPhoto(.claude, now: december) - 0.008) < 0.000_001)
        #expect(ledger.costPerPhoto(.apple) == 0)
    }

    @Test func pausesPaidReadingAtTheLimitUntilTheFirst() {
        let ledger = makeLedger()
        #expect(ledger.monthlyLimit == 5)
        ledger.monthlyLimit = 1
        #expect(ledger.pausedUntil(for: .claude, now: december) == nil)
        // $0.40 a photo: three photos pass $1.
        for _ in 0..<3 { ledger.record(.claude, TokenUsage(inputTokens: 0, outputTokens: 20_000), now: december) }
        let until = ledger.pausedUntil(for: .claude, now: december)
        #expect(until != nil)
        #expect(Calendar.current.component(.month, from: until!) == 1)
        #expect(ledger.pausedUntil(for: .apple, now: december) == nil, "Apple is never paused")
        ledger.monthlyLimit = nil
        #expect(ledger.pausedUntil(for: .claude, now: december) == nil)
    }

    @Test func limitAndTalliesSurviveRelaunch() {
        let defaults = UserDefaults(suiteName: "UsageTests.\(UUID().uuidString)")!
        let first = UsageLedger(defaults: defaults)
        first.monthlyLimit = nil
        first.record(.openai, TokenUsage(inputTokens: 10, outputTokens: 10), now: december)
        let second = UsageLedger(defaults: defaults)
        #expect(second.monthlyLimit == nil)
        #expect(second.thisMonth(now: december)[.openai]?.photos == 1)
    }

    @Test func money() {
        #expect(Money.approx(0.4249) == "≈ $0.42")
        #expect(Money.about(1.2) == "about $1.20")
        #expect(Money.plain(0.004) == "<$0.01")
        #expect(Money.limit(5) == "$5")
    }
}
