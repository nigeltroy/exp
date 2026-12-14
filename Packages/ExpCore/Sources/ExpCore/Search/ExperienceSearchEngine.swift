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

    private func evaluateTextScore(
        for experience: Experience,
        normalizedPhrase: String,
        queryWords: [String]
    ) -> (score: Double, matchedTerms: [String]) {
        guard !queryWords.isEmpty else { return (1.0, []) }

        let indexed = KeywordNormalizer.indexedTerms(for: experience)
        let titleNorm = KeywordNormalizer.normalizePhrase(experience.title)
        let brandNorm = KeywordNormalizer.normalizePhrase(experience.brandOrVenueName ?? "")
        let neighborhoodNorm = KeywordNormalizer.normalizePhrase(experience.location?.neighborhood ?? "")
        let summaryNorm = KeywordNormalizer.normalizePhrase(experience.summary)
        let keywordNorms = experience.keywords.map { KeywordNormalizer.normalizePhrase($0) }
        let highlightedNorms = experience.highlightedItems.map { KeywordNormalizer.normalizePhrase($0.name) }

        var score = 0.0
        var matched: [String] = []

        // Check full-phrase matches first (e.g. "Area A", "Kuro Atelier", "heavyweight boxy")
        let compactPhrase = KeywordNormalizer.compactForm(normalizedPhrase)
        if neighborhoodNorm == normalizedPhrase {
            score += 45
            matched.append(normalizedPhrase)
        } else if brandNorm == normalizedPhrase || titleNorm == normalizedPhrase {
            score += 50
            matched.append(normalizedPhrase)
        } else if keywordNorms.contains(normalizedPhrase) || indexed.contains(compactPhrase) {
            score += 38
            matched.append(normalizedPhrase)
        } else if highlightedNorms.contains(where: { $0.contains(normalizedPhrase) }) {
            score += 36
            matched.append(normalizedPhrase)
        }

        // Every word in query must match at least one indexed field/term
        for word in queryWords {
            let compactWord = KeywordNormalizer.compactForm(word)
            let wordVariants = Set(KeywordNormalizer.tokenize(word) + [word, compactWord])

            var wordScore = 0.0
            if wordVariants.contains(where: { indexed.contains($0) }) {
                wordScore = 26
            } else if titleNorm.contains(word) || brandNorm.contains(word) {
                wordScore = 22
            } else if neighborhoodNorm.contains(word) {
                wordScore = 24
            } else if highlightedNorms.contains(where: { $0.contains(word) || KeywordNormalizer.compactForm($0).contains(compactWord) }) {
                wordScore = 22
            } else if keywordNorms.contains(where: { $0.contains(word) || KeywordNormalizer.compactForm($0).contains(compactWord) }) {
                wordScore = 20
            } else if summaryNorm.contains(word) {
                wordScore = 10
            }

            guard wordScore > 0 else { return (0, []) }
            score += wordScore
            if !matched.contains(word) {
                matched.append(word)
            }
        }

        return (score, matched)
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
