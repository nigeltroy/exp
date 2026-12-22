import Foundation
import Observation

/// One provider's reading over a period.
nonisolated struct ProviderTally: Equatable, Codable, Sendable {
    var photos = 0
    var inputTokens = 0
    var outputTokens = 0
    var cost = 0.0

    mutating func add(_ usage: TokenUsage, cost: Double) {
        photos += 1
        inputTokens += usage.inputTokens
        outputTokens += usage.outputTokens
        self.cost += cost
    }
}

/// Where remote extractors report the tokens each request used. They run off the main actor, so the sink
/// forwards to the ledger through a callback set at launch.
nonisolated final class UsageSink: @unchecked Sendable {
    static let shared = UsageSink()
    private let lock = NSLock()
    private var handler: (@Sendable (AIProvider, TokenUsage) -> Void)?

    func setHandler(_ handler: @escaping @Sendable (AIProvider, TokenUsage) -> Void) {
        lock.withLock { self.handler = handler }
    }

    func report(_ provider: AIProvider, _ usage: TokenUsage) {
        let handler = lock.withLock { self.handler }
        handler?(provider, usage)
    }
}

/// What reading photos has cost, this month and since the start, by provider, and the monthly limit.
/// Kept in UserDefaults on this iPhone.
@Observable
final class UsageLedger {
    /// "2026-12" → provider → tally.
    private(set) var months: [String: [AIProvider: ProviderTally]] = [:]
    /// Pause reading at this much a month, or nil for no limit. $5 unless changed.
    var monthlyLimit: Double? {
        didSet { defaults.set(monthlyLimit ?? -1, forKey: Key.limit) }
    }

    static let limitOptions: [Double?] = [nil, 1, 5, 10, 20, 50]
    static let defaultLimit = 5.0

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let calendar: Calendar

    init(defaults: UserDefaults = .standard, calendar: Calendar = .current) {
        self.defaults = defaults
        self.calendar = calendar
        let stored = defaults.object(forKey: Key.limit) as? Double
        monthlyLimit = stored.map { $0 < 0 ? nil : $0 } ?? Self.defaultLimit
        if let data = defaults.data(forKey: Key.months),
           let decoded = try? JSONDecoder().decode([String: [String: ProviderTally]].self, from: data) {
            months = decoded.mapValues { tallies in
                Dictionary(uniqueKeysWithValues: tallies.compactMap { key, value in AIProvider(rawValue: key).map { ($0, value) } })
            }
        }
    }

    /// Sends every remote request's usage here.
    func listen() {
        UsageSink.shared.setHandler { [weak self] provider, usage in
            Task { @MainActor in self?.record(provider, usage) }
        }
    }

    func record(_ provider: AIProvider, _ usage: TokenUsage, now: Date = .now) {
        let key = monthKey(now)
        var month = months[key] ?? [:]
        var tally = month[provider] ?? ProviderTally()
        tally.add(usage, cost: Pricing.cost(usage, provider: provider, on: now))
        month[provider] = tally
        months[key] = month
        save()
    }

    // MARK: Reading

    func thisMonth(now: Date = .now) -> [AIProvider: ProviderTally] { months[monthKey(now)] ?? [:] }

    func spentThisMonth(now: Date = .now) -> Double { thisMonth(now: now).values.reduce(0) { $0 + $1.cost } }

    func sinceStart() -> [AIProvider: ProviderTally] {
        var total: [AIProvider: ProviderTally] = [:]
        for month in months.values {
            for (provider, tally) in month {
                var sum = total[provider] ?? ProviderTally()
                sum.photos += tally.photos
                sum.inputTokens += tally.inputTokens
                sum.outputTokens += tally.outputTokens
                sum.cost += tally.cost
                total[provider] = sum
            }
        }
        return total
    }

    /// Everything spent since the start.
    var totalSpend: Double { months.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.cost } } }

    /// A paid provider has read a photo: Settings shows Usage this month from then on.
    var hasPaidUsage: Bool { sinceStart().contains { $0.key.needsKey && $0.value.photos > 0 } }

    /// The running average for a provider, else the seeded estimate.
    func costPerPhoto(_ provider: AIProvider, now: Date = .now) -> Double {
        guard provider.needsKey else { return 0 }
        if let tally = sinceStart()[provider], tally.photos > 0 {
            // Re-priced at today's list price, so a price change shows at once.
            let average = TokenUsage(inputTokens: tally.inputTokens / tally.photos, outputTokens: tally.outputTokens / tally.photos)
            return Pricing.cost(average, provider: provider, on: now)
        }
        return Pricing.seededCostPerPhoto(provider, on: now)
    }

    func estimate(photos: Int, provider: AIProvider, now: Date = .now) -> Double {
        Double(photos) * costPerPhoto(provider, now: now)
    }

    /// What's left of the limit this month (nil with no limit).
    func leftThisMonth(now: Date = .now) -> Double? {
        monthlyLimit.map { max(0, $0 - spentThisMonth(now: now)) }
    }

    /// Paid reading pauses until this date once the month's spend reaches the limit. Apple is never paused.
    func pausedUntil(for provider: AIProvider, now: Date = .now) -> Date? {
        guard provider.needsKey, let limit = monthlyLimit, spentThisMonth(now: now) >= limit else { return nil }
        return startOfNextMonth(after: now)
    }

    func startOfNextMonth(after date: Date = .now) -> Date {
        let start = calendar.dateInterval(of: .month, for: date)?.start ?? date
        return calendar.date(byAdding: .month, value: 1, to: start) ?? date
    }

    /// "January 1", in sentences and on cards alike.
    func nextResetLabel(now: Date = .now) -> String {
        startOfNextMonth(after: now).formatted(.dateTime.month(.wide).day())
    }

    private func monthKey(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    private func save() {
        let encodable = months.mapValues { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.rawValue, $0.value) }) }
        defaults.set(try? JSONEncoder().encode(encodable), forKey: Key.months)
    }

    /// Reset app: forgets spending and the limit, here and in UserDefaults.
    func reset() {
        months = [:]
        monthlyLimit = Self.defaultLimit
        defaults.removeObject(forKey: Key.months)
        defaults.removeObject(forKey: Key.limit)
    }

    /// The Map's paused card: what's left to read. "120 photos are left", "2 shared items are left",
    /// "120 photos and 1 shared item are left".
    nonisolated static func pausedBody(photos: Int, shares: Int, provider: AIProvider, resetLabel: String) -> String {
        let photoText = "\(photos.formatted()) \(photos == 1 ? "photo" : "photos")"
        let shareText = "\(shares.formatted()) shared \(shares == 1 ? "item" : "items")"
        let what: String
        let verb: String
        switch (photos > 0, shares > 0) {
        case (true, true): what = "\(photoText) and \(shareText)"; verb = "are"
        case (false, true): what = shareText; verb = shares == 1 ? "is" : "are"
        default: what = photoText; verb = photos == 1 ? "is" : "are"
        }
        return "\(what) \(verb) left to read with \(provider.displayName). exp. carries on \(resetLabel), or as soon as you raise the limit."
    }

    private enum Key {
        static let months = "usage.months"
        static let limit = "usage.monthlyLimit"
    }
}
