import Foundation

/// A text as plain words: lower case, no accents or punctuation, so "What’s near me?" is `whats near me`.
nonisolated struct AskText: Equatable, Sendable {
    let tokens: [String]

    init(_ text: String) {
        tokens = text
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "'", with: "")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    init(tokens: [String]) { self.tokens = tokens }

    func contains(_ phrase: [String]) -> Bool { index(of: phrase) != nil }

    func contains(_ phrase: String) -> Bool { contains(phrase.split(separator: " ").map(String.init)) }

    func index(of phrase: [String], from start: Int = 0) -> Int? {
        guard !phrase.isEmpty, tokens.count - start >= phrase.count else { return nil }
        return (start...(tokens.count - phrase.count)).first { Array(tokens[$0..<($0 + phrase.count)]) == phrase }
    }

    /// Whether a saved name is meant as a name. In "any sushi places?" a place called Sushi isn't.
    func names(_ name: [String]) -> Bool {
        guard let start = index(of: name) else { return false }
        guard name.count == 1 else { return true }
        let next = tokens.dropFirst(start + 1).first ?? "", previous = tokens[..<start].last ?? ""
        return !["place", "places", "spot", "spots"].contains(next) && !["any", "some", "more", "all"].contains(previous)
    }

    func removing(_ phrase: [String]) -> AskText {
        guard let index = index(of: phrase) else { return self }
        var rest = tokens
        rest.removeSubrange(index..<(index + phrase.count))
        return AskText(tokens: rest)
    }

    /// Words that say nothing about what to look for.
    static let fillers: Set<String> = [
        "a", "an", "the", "any", "some", "all", "my", "me", "i", "ive", "is", "are", "was", "there", "do", "does", "did", "have", "has",
        "had", "what", "whats", "which", "where", "when", "who", "how", "about", "of", "in", "on", "at", "to", "for", "from", "and",
        "or", "with", "that", "this", "it", "its", "them", "those", "these", "they", "ones", "one", "show", "find", "list", "give",
        "tell", "see", "get", "got", "can", "could", "you", "please", "saved", "save", "place", "places", "spot", "spots", "thing",
        "things", "somewhere", "anywhere", "anything", "something", "everything", "here", "now", "near", "by", "exp", "good", "best"
    ]

    /// Whether a saved name says enough to be recognised in a question. "The Bar" or "Tonight" doesn't.
    static func isDistinctName(_ name: String) -> Bool {
        let text = AskText(name)
        let plain = AskLexicon.read(text)
        return text.tokens.joined().count >= 3 && !text.tokens.allSatisfy { fillers.contains($0) || plain.used.contains($0) }
    }
}

/// The words exp. understands without the model: kinds of place, around here, days, and tried or not.
nonisolated enum AskLexicon {
    struct Reading: Equatable {
        var kinds: [ExperienceCategory] = []
        var isNear = false
        var dates: AskDates?
        var status: AskQuery.Status?
        var asksHours = false
        /// Asks to change something: "delete this".
        var isCommand = false
        /// "What about…", "which of those…"
        var continues = false
        /// "it", "they": the place just mentioned.
        var pointsBack = false
        /// "Show me all my…" is a new question.
        var startsOver = false
        var saysAnywhere = false
        var saysSaved = false
        /// Could be about what's saved, even with no condition: "What do I have?"
        var mentionsSaved = false
        var isEnglish = false
        /// Every word that was understood.
        var used: Set<String> = []
    }

    static func read(_ text: AskText) -> Reading {
        var reading = Reading()
        let tokens = Set(text.tokens)

        /// Whether any phrase is there, noting its words as used.
        func says(_ phrases: [String]) -> Bool {
            let found = phrases.filter { text.contains($0) }
            for phrase in found { reading.used.formUnion(phrase.split(separator: " ").map(String.init)) }
            return !found.isEmpty
        }

        // Kinds, longest phrase first, each word used once: "clothing shops" isn't also "shops".
        var free = text.tokens.map { Optional($0) }
        for entry in kindPhrases where entry.phrase.count <= free.count {
            for start in 0...(free.count - entry.phrase.count) {
                let span = start..<(start + entry.phrase.count)
                guard Array(free[span]) == entry.phrase.map({ Optional($0) }) else { continue }
                for index in span { free[index] = nil }
                reading.used.formUnion(entry.phrase)
                for kind in entry.kinds where !reading.kinds.contains(kind) { reading.kinds.append(kind) }
            }
        }
        reading.kinds.sort { order($0) < order($1) }

        reading.isNear = says(nearPhrases)
        reading.dates = dates(in: text)
        if reading.dates != nil {
            reading.used.formUnion(["today", "tonight", "tomorrow", "week", "weekend", "month", "next"] + AskDates.months + AskDates.weekdays)
        }

        let tried = ["tried", "been", "visited", "done", "seen", "watched", "explored"]
        if says(["to try", "untried"]) || (isNegated(tried, in: text) && says(tried)) {
            reading.used.formUnion(["havent", "not", "never", "yet"])
            reading.status = .toTry
        } else if says(tried) {
            reading.status = .done
        }

        reading.asksHours = says(["hours", "opening hours", "open", "opens", "opening", "opening times", "close", "closes", "closing"])
            // "Close by", "close to me" and "open air" aren't about hours.
            && !(says(["close by", "close to", "open air"]) && tokens.isDisjoint(with: ["hours", "opens", "opening", "closes", "closing"]))
        let start = text.tokens.drop { ["please", "can", "could", "you", "exp"].contains($0) }.first
        reading.isCommand = start.map { ["delete", "remove", "mark", "add", "rename", "change", "edit", "move", "undo"].contains($0) } ?? false

        reading.pointsBack = !tokens.isDisjoint(with: ["it", "they", "them", "those", "these", "their", "its", "that"])
        reading.continues = ["what about", "how about", "and", "only", "just"].contains { text.index(of: $0.split(separator: " ").map(String.init)) == 0 }
            || !tokens.isDisjoint(with: ["them", "those", "these", "ones"])
        reading.saysAnywhere = says(["anywhere", "everywhere"])
        reading.saysSaved = tokens.contains("saved")
        reading.startsOver = !reading.continues && (reading.saysSaved || tokens.contains("all")) && !reading.kinds.isEmpty
        reading.mentionsSaved = !tokens.isDisjoint(with: ["saved", "save", "have", "all", "everything", "places", "things", "list", "exp"])
        // Only words no other language shares: "restaurants" and "on" are French too, and "was" is German.
        reading.isEnglish = reading.isNear || !tokens.isDisjoint(with: [
            "any", "the", "my", "what", "whats", "which", "where", "when", "how", "show", "have", "havent", "ive", "saved", "there", "around",
            "with", "about", "things", "places", "anything", "something", "somewhere"
        ])
        return reading
    }

    /// "Haven't I tried", "not yet been": the "not" belongs to the verb, unlike in "I've been to, not far from here".
    private static func isNegated(_ verbs: [String], in text: AskText) -> Bool {
        text.tokens.indices.contains { index in
            guard verbs.contains(text.tokens[index]) else { return false }
            let before = text.tokens[..<index].last { !["i", "we", "yet", "ever", "actually", "even", "already", "have", "been"].contains($0) }
            return before.map { ["havent", "not", "never"].contains($0) } ?? false
        }
    }

    static func order(_ kind: ExperienceCategory) -> Int { ExperienceCategory.allCases.firstIndex(of: kind) ?? 0 }

    private static let nearPhrases = [
        "around here", "round here", "near here", "nearby", "near by", "near me", "around me", "close by", "closeby", "close to me",
        "close to here", "by me", "closest", "nearest", "in the area", "in this area", "walking distance", "where i am", "not far"
    ]

    private static func dates(in text: AskText) -> AskDates? {
        if text.contains("tonight") { return .tonight }
        if text.contains("today") { return .today }
        if text.contains("tomorrow") { return .tomorrow }
        if text.contains("next weekend") { return .nextWeekend }
        if text.contains("weekend") { return .thisWeekend }
        if text.contains("next week") { return .nextWeek }
        if text.contains("this week") { return .thisWeek }
        if text.contains("this month") { return .thisMonth }
        if text.contains("next month") { return .nextMonth }
        for (index, day) in AskDates.weekdays.enumerated() where text.contains(day) || text.contains(day + "s") { return .weekday(index + 1) }
        for (index, month) in AskDates.months.enumerated() where text.contains(month) {
            // "You may" and "march" are words too.
            if ["may", "march"].contains(month), !["in", "this", "next", "during"].contains(where: { text.contains([$0, month]) }) { continue }
            return .month(index + 1)
        }
        return nil
    }

    /// Phrases for each kind, one and several, longest first.
    private static let kindPhrases: [(phrase: [String], kinds: [ExperienceCategory])] = {
        var phrases: [[String]: [ExperienceCategory]] = [:]
        func add(_ text: String, _ kinds: [ExperienceCategory]) {
            let tokens = AskText(text).tokens
            guard let last = tokens.last else { return }
            for ending in [last, last + "s", last + "es", last.hasSuffix("y") ? String(last.dropLast()) + "ies" : last] {
                phrases[tokens.dropLast() + [ending]] = kinds
            }
        }
        for kind in ExperienceCategory.allCases where kind != .other {
            for word in [kind.rawValue, kind.singular] + kind.searchWords + (moreWords[kind] ?? []) { add(word, [kind]) }
            phrases[AskText(kind.plural).tokens] = [kind]
        }
        // On its own "show" is mostly "show me", and "shows" are on a stage or on TV.
        phrases[["show"]] = nil
        phrases[["shows"]] = [.concert, .film]
        let eateries = ExperienceCategory.allCases.filter(\.isEatery)
        for text in ["place to eat", "places to eat", "somewhere to eat", "food place", "eat", "eatery"] { add(text, eateries) }
        return phrases.map { ($0.key, $0.value) }.sorted {
            $0.0.count != $1.0.count ? $0.0.count > $1.0.count : $0.0.joined(separator: " ") < $1.0.joined(separator: " ")
        }
    }()

    /// Everyday words that aren't in `searchWords`, because Search would then match them too.
    private static let moreWords: [ExperienceCategory: [String]] = [
        .cafe: ["coffee", "coffee shop", "coffee place"],
        .bakery: ["dessert", "dessert place"],
        .bar: ["pub", "cocktail", "cocktail bar", "wine bar"],
        .shop: ["store"],
        .clothing: ["clothes", "clothes shop", "clothing store", "clothing shop"],
        .jewelry: ["jewellery", "jewelry store", "jewellery shop", "jeweller", "jeweler"],
        .furniture: ["furniture store"],
        .beauty: ["wellness", "beauty place", "salon"],
        .concert: ["concert"],
        .stay: ["places to stay", "somewhere to stay", "accommodation"],
        .outdoors: ["outdoor", "park", "hike", "trail", "beach"],
        .film: ["film", "tv", "tv show", "tv series"]
    ]
}

extension ExperienceCategory {
    /// "1 saved café"
    nonisolated var singular: String {
        switch self {
        case .restaurant: "restaurant"
        case .cafe: "café"
        case .bakery: "bakery"
        case .bar: "bar"
        case .shop: "shop"
        case .clothing: "clothing shop"
        case .jewelry: "jewelry shop"
        case .furniture: "furniture shop"
        case .beauty: "beauty and wellness place"
        case .market: "market"
        case .concert: "concert or show"
        case .event: "event"
        case .culture: "culture spot"
        case .stay: "place to stay"
        case .outdoors: "outdoor spot"
        case .activity: "activity"
        case .film: "film or show"
        case .other: "place"
        }
    }

    /// "2 saved cafés"
    nonisolated var plural: String {
        switch self {
        case .restaurant: "restaurants"
        case .cafe: "cafés"
        case .bakery: "bakeries"
        case .bar: "bars"
        case .shop: "shops"
        case .clothing: "clothing shops"
        case .jewelry: "jewelry shops"
        case .furniture: "furniture shops"
        case .beauty: "beauty and wellness places"
        case .market: "markets"
        case .concert: "concerts and shows"
        case .event: "events"
        case .culture: "culture spots"
        case .stay: "places to stay"
        case .outdoors: "outdoor spots"
        case .activity: "activities"
        case .film: "films and shows"
        case .other: "places"
        }
    }
}
