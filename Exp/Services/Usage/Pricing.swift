import Foundation

/// Tokens one request used, as the provider's response reports them.
nonisolated struct TokenUsage: Equatable, Codable, Sendable {
    var inputTokens: Int
    var outputTokens: Int
}

/// List prices per model, in US dollars per million tokens. Update when a provider changes its prices.
/// Sources (checked Dec 22, 2026): platform.claude.com/docs/en/about-claude/pricing,
/// aistudio.google.com/docs/pricing, developers.openai.com/docs/models/gpt-6-luna.
nonisolated struct ModelPrice: Equatable, Sendable {
    var inputPerMillion: Double
    var outputPerMillion: Double
    /// Prices that start on a date (Gemini 3.6 Flash doubles on Jan 1, 2027).
    var from: Date = .distantPast

    func cost(_ usage: TokenUsage) -> Double {
        (Double(usage.inputTokens) * inputPerMillion + Double(usage.outputTokens) * outputPerMillion) / 1_000_000
    }
}

nonisolated enum Pricing {
    private static let geminiIncrease = DateComponents(calendar: Calendar(identifier: .gregorian),
                                                       timeZone: TimeZone(identifier: "UTC"),
                                                       year: 2027, month: 1, day: 1).date!

    /// Every price a provider's model has had, oldest first.
    static func prices(for provider: AIProvider) -> [ModelPrice] {
        switch provider {
        case .apple: [ModelPrice(inputPerMillion: 0, outputPerMillion: 0)]
        case .claude: [ModelPrice(inputPerMillion: 4, outputPerMillion: 20)]
        case .gemini: [ModelPrice(inputPerMillion: 0.75, outputPerMillion: 3.75),
                       ModelPrice(inputPerMillion: 1.5, outputPerMillion: 7.5, from: geminiIncrease)]
        case .openai: [ModelPrice(inputPerMillion: 0.10, outputPerMillion: 0.50)]
        }
    }

    static func price(for provider: AIProvider, on date: Date = .now) -> ModelPrice {
        prices(for: provider).last { $0.from <= date } ?? prices(for: provider)[0]
    }

    static func cost(_ usage: TokenUsage, provider: AIProvider, on date: Date = .now) -> Double {
        price(for: provider, on: date).cost(usage)
    }

    /// Before any photo has been read: a photo of about 1,600 input tokens (image and prompt) and 300 output.
    static let typicalPhoto = TokenUsage(inputTokens: 1_600, outputTokens: 300)

    static func seededCostPerPhoto(_ provider: AIProvider, on date: Date = .now) -> Double {
        cost(typicalPhoto, provider: provider, on: date)
    }

    /// Average seconds per photo for the time estimates.
    static func secondsPerPhoto(_ provider: AIProvider) -> Double {
        provider == .apple ? ScanEstimate.appleSecondsPerPhoto : 3
    }

    /// "Anthropic", "Google", "OpenAI": who a photo is sent to.
    static func company(_ provider: AIProvider) -> String {
        switch provider {
        case .apple: "Apple"
        case .claude: "Anthropic"
        case .gemini: "Google"
        case .openai: "OpenAI"
        }
    }
}

/// "≈ $0.42" in lists, "about $0.42" in sentences.
nonisolated enum Money {
    static func approx(_ dollars: Double) -> String { "≈ " + plain(dollars) }
    static func about(_ dollars: Double) -> String { "about " + plain(dollars) }

    static func plain(_ dollars: Double) -> String {
        if dollars > 0 && dollars < 0.01 { return "<$0.01" }
        return "$" + dollars.formatted(.number.precision(.fractionLength(2)).grouping(.automatic))
    }

    /// Whole-dollar limits: "$5".
    static func limit(_ dollars: Double) -> String {
        "$" + dollars.formatted(.number.precision(.fractionLength(0)))
    }
}
