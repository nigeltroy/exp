import Foundation

public enum ExperienceLens: String, Codable, CaseIterable, Hashable, Sendable {
    case all
    case nearby
    case upcoming
    case online

    public var displayName: String {
        switch self {
        case .all: return "All"
        case .nearby: return "Nearby"
        case .upcoming: return "Upcoming"
        case .online: return "Online"
        }
    }
}

public struct SearchQuery: Hashable, Sendable {
    public var text: String
    public var lens: ExperienceLens
    public var categories: Set<ExperienceCategory>
    public var neighborhood: String?
    public var onlyOpenNow: Bool
    public var onlyActive: Bool
    public var userLocation: GeoCoordinate?
    public var maxDistanceMeters: Double?
    public var upcomingWindowDays: Int
    public var referenceDate: Date

    public init(
        text: String = "",
        lens: ExperienceLens = .all,
        categories: Set<ExperienceCategory> = [],
        neighborhood: String? = nil,
        onlyOpenNow: Bool = false,
        onlyActive: Bool = true,
        userLocation: GeoCoordinate? = nil,
        maxDistanceMeters: Double? = nil,
        upcomingWindowDays: Int = 14,
        referenceDate: Date = Date()
    ) {
        self.text = text
        self.lens = lens
        self.categories = categories
        self.neighborhood = neighborhood
        self.onlyOpenNow = onlyOpenNow
        self.onlyActive = onlyActive
        self.userLocation = userLocation
        self.maxDistanceMeters = maxDistanceMeters
        self.upcomingWindowDays = upcomingWindowDays
        self.referenceDate = referenceDate
    }
}

public struct SearchMatch: Hashable, Identifiable, Sendable {
    public var id: UUID { experience.id }
    public let experience: Experience
    public let score: Double
    public let distanceMeters: Double?
    public let matchedTerms: [String]
    public let isOpenNow: Bool?

    public init(
        experience: Experience,
        score: Double,
        distanceMeters: Double?,
        matchedTerms: [String],
        isOpenNow: Bool?
    ) {
        self.experience = experience
        self.score = score
        self.distanceMeters = distanceMeters
        self.matchedTerms = matchedTerms
        self.isOpenNow = isOpenNow
    }
}

/// Multi-facet search and ranking engine operating over the central Experience database.
public struct ExperienceSearchEngine: Sendable {
    public init() {}

    public func search(_ experiences: [Experience], query: SearchQuery) -> [SearchMatch] {
        let normalizedPhrase = KeywordNormalizer.normalizePhrase(query.text)
        let queryWords = normalizedPhrase.split(separator: " ").map(String.init)
        let normalizedNeighborhood = query.neighborhood.map { KeywordNormalizer.normalizePhrase($0) }
        let upcomingWindowSeconds = TimeInterval(max(1, query.upcomingWindowDays)) * 86_400

        var matches: [SearchMatch] = []

        for experience in experiences {
            guard passesHardFilters(
                experience,
                query: query,
                normalizedNeighborhood: normalizedNeighborhood,
                upcomingWindowSeconds: upcomingWindowSeconds
            ) else {
                continue
            }

            let distance = distanceMeters(for: experience, from: query.userLocation)
            if let maxDistance = query.maxDistanceMeters {
                guard let distance, distance <= maxDistance else { continue }
            }

            let isOpen = experience.openingHours?.isOpen(at: query.referenceDate)
            if query.onlyOpenNow && isOpen != true {
                continue
            }

            let textScoreResult = evaluateTextScore(
                for: experience,
                normalizedPhrase: normalizedPhrase,
                queryWords: queryWords
            )
            if !queryWords.isEmpty && textScoreResult.score <= 0 {
                continue
            }

            var totalScore = textScoreResult.score
            totalScore += contextBoost(
                experience: experience,
                query: query,
                distanceMeters: distance,
                isOpenNow: isOpen
            )

            matches.append(
                SearchMatch(
                    experience: experience,
                    score: totalScore,
                    distanceMeters: distance,
                    matchedTerms: textScoreResult.matchedTerms,
                    isOpenNow: isOpen
                )
            )
        }

        return matches.sorted { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.001 {
                return lhs.score > rhs.score
            }
            if let lDist = lhs.distanceMeters, let rDist = rhs.distanceMeters, abs(lDist - rDist) > 1 {
                return lDist < rDist
            }
            return lhs.experience.updatedAt > rhs.experience.updatedAt
        }
    }

    private func passesHardFilters(
        _ experience: Experience,
        query: SearchQuery,
        normalizedNeighborhood: String?,
        upcomingWindowSeconds: TimeInterval
    ) -> Bool {
        if query.onlyActive && !experience.isActive {
            return false
        }
        if !query.categories.isEmpty && !query.categories.contains(experience.category) {
            return false
        }
        if let targetNeighborhood = normalizedNeighborhood, !targetNeighborhood.isEmpty {
            let expNeighborhood = KeywordNormalizer.normalizePhrase(experience.location?.neighborhood ?? "")
            guard expNeighborhood.contains(targetNeighborhood) else { return false }
        }

        switch query.lens {
        case .all:
            return true
        case .nearby:
            return experience.hasPhysicalLocation
        case .upcoming:
            return experience.occurrences.contains {
                $0.isUpcoming(from: query.referenceDate, within: upcomingWindowSeconds)
            }
        case .online:
            return experience.kind == .onlineItem || experience.websiteURL != nil
        }
    }

    private func distanceMeters(for experience: Experience, from userLocation: GeoCoordinate?) -> Double? {
        guard let userLocation, let location = experience.location else { return nil }
        return userLocation.distanceMeters(to: location.coordinate)
    }

    private struct IndexedTextFields {
        let indexed: Set<String>
        let title: String
        let brand: String
        let neighborhood: String
        let summary: String
        let keywords: [String]
        let highlighted: [String]

        init(experience: Experience) {
            indexed = KeywordNormalizer.indexedTerms(for: experience)
            title = KeywordNormalizer.normalizePhrase(experience.title)
            brand = KeywordNormalizer.normalizePhrase(experience.brandOrVenueName ?? "")
            neighborhood = KeywordNormalizer.normalizePhrase(experience.location?.neighborhood ?? "")
            summary = KeywordNormalizer.normalizePhrase(experience.summary)
            keywords = experience.keywords.map { KeywordNormalizer.normalizePhrase($0) }
            highlighted = experience.highlightedItems.map { KeywordNormalizer.normalizePhrase($0.name) }
        }
    }

    private func evaluateTextScore(
        for experience: Experience,
        normalizedPhrase: String,
        queryWords: [String]
    ) -> (score: Double, matchedTerms: [String]) {
        guard !queryWords.isEmpty else { return (1.0, []) }

        let fields = IndexedTextFields(experience: experience)
        var score = phraseMatchBonus(normalizedPhrase: normalizedPhrase, fields: fields)
        var matched: [String] = score > 0 ? [normalizedPhrase] : []

        for word in queryWords {
            let wordScore = scoreWord(word, fields: fields)
            guard wordScore > 0 else { return (0, []) }
            score += wordScore
            if !matched.contains(word) {
                matched.append(word)
            }
        }
        return (score, matched)
    }

    private func phraseMatchBonus(normalizedPhrase: String, fields: IndexedTextFields) -> Double {
        let compactPhrase = KeywordNormalizer.compactForm(normalizedPhrase)
        if fields.neighborhood == normalizedPhrase { return 45 }
        if fields.brand == normalizedPhrase || fields.title == normalizedPhrase { return 50 }
        if fields.keywords.contains(normalizedPhrase) || fields.indexed.contains(compactPhrase) { return 38 }
        if fields.highlighted.contains(where: { $0.contains(normalizedPhrase) }) { return 36 }
        return 0
    }

    private func scoreWord(_ word: String, fields: IndexedTextFields) -> Double {
        let compactWord = KeywordNormalizer.compactForm(word)
        let wordVariants = Set(KeywordNormalizer.tokenize(word) + [word, compactWord])

        if wordVariants.contains(where: { fields.indexed.contains($0) }) { return 26 }
        if fields.title.contains(word) || fields.brand.contains(word) { return 22 }
        if fields.neighborhood.contains(word) { return 24 }
        if fields.highlighted.contains(where: { matchesField($0, word: word, compactWord: compactWord) }) { return 22 }
        if fields.keywords.contains(where: { matchesField($0, word: word, compactWord: compactWord) }) { return 20 }
        if fields.summary.contains(word) { return 10 }
        return 0
    }

    private func matchesField(_ field: String, word: String, compactWord: String) -> Bool {
        field.contains(word) || KeywordNormalizer.compactForm(field).contains(compactWord)
    }

    private func contextBoost(
        experience: Experience,
        query: SearchQuery,
        distanceMeters: Double?,
        isOpenNow: Bool?
    ) -> Double {
        var boost = 0.0
        if let distanceMeters {
            // Smooth proximity boost up to +15 points within 5km
            let proximityFactor = max(0.0, 1.0 - (distanceMeters / 5_000.0))
            boost += proximityFactor * (query.lens == .nearby ? 25.0 : 12.0)
        }
        if isOpenNow == true {
            boost += 5.0
        }
        if query.lens == .upcoming, let next = experience.nextUpcomingOccurrence(from: query.referenceDate) {
            let hoursUntil = max(0.0, next.startsAt.timeIntervalSince(query.referenceDate) / 3_600.0)
            boost += max(0.0, 30.0 - (hoursUntil / 12.0))
        }
        return boost
    }
}
