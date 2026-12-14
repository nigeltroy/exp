import Foundation

public struct CalendarSlot: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var startsAt: Date
    public var endsAt: Date
    public var coordinate: GeoCoordinate?

    public init(
        id: String = UUID().uuidString,
        title: String,
        startsAt: Date,
        endsAt: Date,
        coordinate: GeoCoordinate? = nil
    ) {
        self.id = id
        self.title = title
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.coordinate = coordinate
    }
}

public enum RecommendationTriggerKind: String, Codable, Hashable, Sendable {
    case nearbyNow
    case nearFuturePlan
    case upcomingDate
    case onlineDowntime
}

public struct RecommendationContext: Sendable {
    public var referenceDate: Date
    public var userLocation: GeoCoordinate?
    public var plannedEvents: [CalendarSlot]
    public var proximityRadiusMeters: Double
    public var upcomingHorizonDays: Int

    public init(
        referenceDate: Date = Date(),
        userLocation: GeoCoordinate? = nil,
        plannedEvents: [CalendarSlot] = [],
        proximityRadiusMeters: Double = 2_000,
        upcomingHorizonDays: Int = 7
    ) {
        self.referenceDate = referenceDate
        self.userLocation = userLocation
        self.plannedEvents = plannedEvents
        self.proximityRadiusMeters = proximityRadiusMeters
        self.upcomingHorizonDays = upcomingHorizonDays
    }
}

public struct ExperienceRecommendation: Hashable, Identifiable, Sendable {
    public var id: UUID { experience.id }
    public let experience: Experience
    public let score: Double
    public let reason: String
    public let distanceMeters: Double?
    public let triggerKind: RecommendationTriggerKind
    public let suggestedStartDate: Date?

    public init(
        experience: Experience,
        score: Double,
        reason: String,
        distanceMeters: Double?,
        triggerKind: RecommendationTriggerKind,
        suggestedStartDate: Date? = nil
    ) {
        self.experience = experience
        self.score = score
        self.reason = reason
        self.distanceMeters = distanceMeters
        self.triggerKind = triggerKind
        self.suggestedStartDate = suggestedStartDate
    }
}

/// Context-aware ranking engine unlocking experiences by location, schedule, open hours, and dates.
public struct RecommendationEngine: Sendable {
    public init() {}

    public func recommend(
        from experiences: [Experience],
        context: RecommendationContext,
        limit: Int = 12
    ) -> [ExperienceRecommendation] {
        let active = experiences.filter(\.isActive)
        let horizonSeconds = TimeInterval(max(1, context.upcomingHorizonDays)) * 86_400

        var results: [ExperienceRecommendation] = []

        for experience in active {
            if let recommendation = scoreExperience(experience, context: context, horizonSeconds: horizonSeconds) {
                results.append(recommendation)
            }
        }

        return Array(
            results
                .sorted { lhs, rhs in
                    if abs(lhs.score - rhs.score) > 0.01 {
                        return lhs.score > rhs.score
                    }
                    return lhs.experience.updatedAt > rhs.experience.updatedAt
                }
                .prefix(limit)
        )
    }

    public func slotOnlineExperiences(
        from experiences: [Experience],
        context: RecommendationContext,
        limit: Int = 5
    ) -> [ExperienceRecommendation] {
        let onlineItems = experiences.filter { $0.isActive && ($0.kind == .onlineItem || !$0.hasPhysicalLocation) }
        let nextFreeSlot = findNextFreeDowntimeSlot(
            referenceDate: context.referenceDate,
            plannedEvents: context.plannedEvents
        )

        return onlineItems.prefix(limit).enumerated().map { index, item in
            let slotDate = nextFreeSlot.addingTimeInterval(TimeInterval(index * 1_800))
            let highlightSuffix = item.highlightedItems.first.map { " — \($0.name)" } ?? ""
            return ExperienceRecommendation(
                experience: item,
                score: max(10.0, 50.0 - Double(index * 4)),
                reason: "Browse online during free downtime\(highlightSuffix)",
                distanceMeters: nil,
                triggerKind: .onlineDowntime,
                suggestedStartDate: slotDate
            )
        }
    }

    private func scoreExperience(
        _ experience: Experience,
        context: RecommendationContext,
        horizonSeconds: TimeInterval
    ) -> ExperienceRecommendation? {
        // 1. Check upcoming dated occurrences
        if let upcoming = experience.nextUpcomingOccurrence(from: context.referenceDate),
           upcoming.isUpcoming(from: context.referenceDate, within: horizonSeconds) {
            let hoursAway = max(0.0, upcoming.startsAt.timeIntervalSince(context.referenceDate) / 3_600.0)
            let urgencyScore = max(45.0, 95.0 - hoursAway * 0.4)
            let distance = distanceMeters(for: experience, from: context.userLocation)
            let reason = hoursAway < 24
                ? "Happening within 24 hours: \(upcoming.title)"
                : "Coming up soon: \(upcoming.title)"
            return ExperienceRecommendation(
                experience: experience,
                score: urgencyScore,
                reason: reason,
                distanceMeters: distance,
                triggerKind: .upcomingDate,
                suggestedStartDate: upcoming.startsAt
            )
        }

        // 2. Check current proximity for physical places
        if let location = experience.location, let userLocation = context.userLocation {
            let meters = userLocation.distanceMeters(to: location.coordinate)
            if meters <= context.proximityRadiusMeters {
                let isOpen = experience.openingHours?.isOpen(at: context.referenceDate) ?? true
                let proximityScore = (1.0 - meters / max(1.0, context.proximityRadiusMeters)) * 55.0
                let openBonus = isOpen ? 30.0 : 5.0
                let neighborhoodLabel = location.neighborhood.map { " in \($0)" } ?? ""
                let reason = isOpen
                    ? "Open now · \(Int(meters))m away\(neighborhoodLabel)"
                    : "Nearby (\(Int(meters))m\(neighborhoodLabel)) · check hours to plan a visit"
                return ExperienceRecommendation(
                    experience: experience,
                    score: proximityScore + openBonus,
                    reason: reason,
                    distanceMeters: meters,
                    triggerKind: .nearbyNow,
                    suggestedStartDate: context.referenceDate
                )
            }
        }

        // 3. Check proximity to a future planned calendar event
        if let location = experience.location,
           let matchedPlan = nearestFuturePlan(to: location.coordinate, context: context) {
            let planDistance = matchedPlan.coordinate?.distanceMeters(to: location.coordinate) ?? 0
            let afterPlan = matchedPlan.endsAt.addingTimeInterval(900)
            let isOpenAfterPlan = experience.openingHours?.isOpen(at: afterPlan) ?? true
            let bonus = isOpenAfterPlan ? 22.0 : 6.0
            return ExperienceRecommendation(
                experience: experience,
                score: 48.0 + bonus,
                reason: "Near your plan \"\(matchedPlan.title)\" (\(Int(planDistance))m away)",
                distanceMeters: planDistance,
                triggerKind: .nearFuturePlan,
                suggestedStartDate: afterPlan
            )
        }

        // 4. Online / anytime experiences slotted into downtime
        if experience.kind == .onlineItem || !experience.hasPhysicalLocation {
            let freeSlot = findNextFreeDowntimeSlot(
                referenceDate: context.referenceDate,
                plannedEvents: context.plannedEvents
            )
            return ExperienceRecommendation(
                experience: experience,
                score: 32.0,
                reason: "Saved online find ready for free time",
                distanceMeters: nil,
                triggerKind: .onlineDowntime,
                suggestedStartDate: freeSlot
            )
        }

        return nil
    }

    private func distanceMeters(for experience: Experience, from userLocation: GeoCoordinate?) -> Double? {
        guard let userLocation, let location = experience.location else { return nil }
        return userLocation.distanceMeters(to: location.coordinate)
    }

    private func nearestFuturePlan(
        to target: GeoCoordinate,
        context: RecommendationContext
    ) -> CalendarSlot? {
        context.plannedEvents
            .filter { $0.startsAt >= context.referenceDate }
            .compactMap { slot -> (CalendarSlot, Double)? in
                guard let coord = slot.coordinate else { return nil }
                let dist = coord.distanceMeters(to: target)
                guard dist <= context.proximityRadiusMeters else { return nil }
                return (slot, dist)
            }
            .min { $0.1 < $1.1 }?
            .0
    }

    private func findNextFreeDowntimeSlot(referenceDate: Date, plannedEvents: [CalendarSlot]) -> Date {
        let sortedPlans = plannedEvents
            .filter { $0.endsAt > referenceDate }
            .sorted { $0.startsAt < $1.startsAt }

        var candidate = referenceDate.addingTimeInterval(3_600)
        for plan in sortedPlans {
            if candidate.addingTimeInterval(1_800) <= plan.startsAt {
                return candidate
            }
            if plan.endsAt > candidate {
                candidate = plan.endsAt.addingTimeInterval(900)
            }
        }
        return candidate
    }
}
