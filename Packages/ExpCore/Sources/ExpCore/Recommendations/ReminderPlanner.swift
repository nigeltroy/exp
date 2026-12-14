import Foundation

public struct ReminderPreferences: Codable, Hashable, Sendable {
    public var isDailyMorningDigestEnabled: Bool
    public var morningHour: Int
    public var morningMinute: Int
    public var isLocationRemindersEnabled: Bool
    public var geofenceRadiusMeters: Double
    public var isWeeklyRoundupEnabled: Bool
    public var weeklyRoundupWeekday: Weekday

    public init(
        isDailyMorningDigestEnabled: Bool = true,
        morningHour: Int = 8,
        morningMinute: Int = 30,
        isLocationRemindersEnabled: Bool = true,
        geofenceRadiusMeters: Double = 350,
        isWeeklyRoundupEnabled: Bool = true,
        weeklyRoundupWeekday: Weekday = .sunday
    ) {
        self.isDailyMorningDigestEnabled = isDailyMorningDigestEnabled
        self.morningHour = morningHour
        self.morningMinute = morningMinute
        self.isLocationRemindersEnabled = isLocationRemindersEnabled
        self.geofenceRadiusMeters = geofenceRadiusMeters
        self.isWeeklyRoundupEnabled = isWeeklyRoundupEnabled
        self.weeklyRoundupWeekday = weeklyRoundupWeekday
    }
}

public struct DailyMorningReminderPayload: Codable, Hashable, Sendable {
    public var identifier: String
    public var title: String
    public var body: String
    public var experienceIDs: [UUID]
    public var hour: Int
    public var minute: Int

    public init(
        identifier: String,
        title: String,
        body: String,
        experienceIDs: [UUID],
        hour: Int,
        minute: Int
    ) {
        self.identifier = identifier
        self.title = title
        self.body = body
        self.experienceIDs = experienceIDs
        self.hour = hour
        self.minute = minute
    }
}

public struct GeofenceTarget: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "exp.geofence.\(experienceID.uuidString)" }
    public var experienceID: UUID
    public var title: String
    public var neighborhood: String?
    public var coordinate: GeoCoordinate
    public var radiusMeters: Double

    public init(
        experienceID: UUID,
        title: String,
        neighborhood: String?,
        coordinate: GeoCoordinate,
        radiusMeters: Double
    ) {
        self.experienceID = experienceID
        self.title = title
        self.neighborhood = neighborhood
        self.coordinate = coordinate
        self.radiusMeters = radiusMeters
    }
}

public struct WeeklyRoundupDigest: Hashable, Sendable {
    public var generatedAt: Date
    public var headline: String
    public var upcomingDated: [Experience]
    public var nearbyUnlocked: [Experience]
    public var onlineQueue: [Experience]

    public var plainTextSummary: String {
        var lines: [String] = [headline]
        if !upcomingDated.isEmpty {
            let names = upcomingDated.prefix(3).map(\.title).joined(separator: ", ")
            lines.append("Upcoming: \(names)")
        }
        if !nearbyUnlocked.isEmpty {
            let names = nearbyUnlocked.prefix(3).map(\.title).joined(separator: ", ")
            lines.append("Nearby spots: \(names)")
        }
        if !onlineQueue.isEmpty {
            let names = onlineQueue.prefix(3).map(\.title).joined(separator: ", ")
            lines.append("Online finds: \(names)")
        }
        return lines.joined(separator: "\n")
    }

    public init(
        generatedAt: Date,
        headline: String,
        upcomingDated: [Experience],
        nearbyUnlocked: [Experience],
        onlineQueue: [Experience]
    ) {
        self.generatedAt = generatedAt
        self.headline = headline
        self.upcomingDated = upcomingDated
        self.nearbyUnlocked = nearbyUnlocked
        self.onlineQueue = onlineQueue
    }
}

/// Plans daily morning date reminders, dynamic geofence targets (capped under iOS's 20-region limit), and weekly roundups.
public struct ReminderPlanner: Sendable {
    /// Apple CoreLocation enforces a hard 20-region monitoring cap per app; keep 2 slots free.
    public static let maxManagedGeofences = 18

    public init() {}

    public func buildDailyMorningReminder(
        from experiences: [Experience],
        preferences: ReminderPreferences,
        referenceDate: Date = Date(),
        lookaheadDays: Int = 3
    ) -> DailyMorningReminderPayload? {
        guard preferences.isDailyMorningDigestEnabled else { return nil }

        let windowSeconds = TimeInterval(max(1, lookaheadDays)) * 86_400
        let upcoming = experiences
            .filter(\.isActive)
            .compactMap { experience -> (Experience, ScheduledOccurrence)? in
                guard let next = experience.nextUpcomingOccurrence(from: referenceDate),
                      next.isUpcoming(from: referenceDate, within: windowSeconds) else {
                    return nil
                }
                return (experience, next)
            }
            .sorted { $0.1.startsAt < $1.1.startsAt }

        guard !upcoming.isEmpty else { return nil }

        let title = upcoming.count == 1
            ? "Coming up: \(upcoming[0].0.title)"
            : "\(upcoming.count) experiences coming up"

        let previewNames = upcoming.prefix(3).map { $0.0.title }.joined(separator: " · ")
        let body = upcoming.count == 1
            ? upcoming[0].1.title
            : "On your radar soon: \(previewNames)"

        return DailyMorningReminderPayload(
            identifier: "exp.daily.morning.digest",
            title: title,
            body: body,
            experienceIDs: upcoming.map(\.0.id),
            hour: preferences.morningHour,
            minute: preferences.morningMinute
        )
    }

    public func selectGeofenceTargets(
        from experiences: [Experience],
        userLocation: GeoCoordinate?,
        preferences: ReminderPreferences,
        maxCount: Int = ReminderPlanner.maxManagedGeofences
    ) -> [GeofenceTarget] {
        guard preferences.isLocationRemindersEnabled else { return [] }
        let clampedLimit = min(max(0, maxCount), Self.maxManagedGeofences)
        let clampedRadius = min(max(100.0, preferences.geofenceRadiusMeters), 2_000.0)

        let physical = experiences.filter { $0.isActive && $0.location != nil }
        let sorted: [Experience]
        if let userLocation {
            sorted = physical.sorted { lhs, rhs in
                let lDist = lhs.location.map { userLocation.distanceMeters(to: $0.coordinate) } ?? .greatestFiniteMagnitude
                let rDist = rhs.location.map { userLocation.distanceMeters(to: $0.coordinate) } ?? .greatestFiniteMagnitude
                return lDist < rDist
            }
        } else {
            sorted = physical.sorted { $0.updatedAt > $1.updatedAt }
        }

        return sorted.prefix(clampedLimit).compactMap { experience in
            guard let location = experience.location else { return nil }
            return GeofenceTarget(
                experienceID: experience.id,
                title: experience.title,
                neighborhood: location.neighborhood,
                coordinate: location.coordinate,
                radiusMeters: clampedRadius
            )
        }
    }

    public func buildWeeklyRoundup(
        from experiences: [Experience],
        userLocation: GeoCoordinate?,
        referenceDate: Date = Date()
    ) -> WeeklyRoundupDigest {
        let active = experiences.filter(\.isActive)
        let weekSeconds: TimeInterval = 7 * 86_400

        let upcomingDated = active
            .filter { exp in
                exp.nextUpcomingOccurrence(from: referenceDate)
                    .map { $0.isUpcoming(from: referenceDate, within: weekSeconds) } ?? false
            }
            .sorted { lhs, rhs in
                let lDate = lhs.nextUpcomingOccurrence(from: referenceDate)?.startsAt ?? .distantFuture
                let rDate = rhs.nextUpcomingOccurrence(from: referenceDate)?.startsAt ?? .distantFuture
                return lDate < rDate
            }

        let physical = active.filter(\.hasPhysicalLocation)
        let nearbyUnlocked: [Experience]
        if let userLocation {
            nearbyUnlocked = physical
                .sorted { lhs, rhs in
                    let lDist = lhs.location.map { userLocation.distanceMeters(to: $0.coordinate) } ?? .greatestFiniteMagnitude
                    let rDist = rhs.location.map { userLocation.distanceMeters(to: $0.coordinate) } ?? .greatestFiniteMagnitude
                    return lDist < rDist
                }
                .prefix(5)
                .map { $0 }
        } else {
            nearbyUnlocked = Array(physical.prefix(5))
        }

        let onlineQueue = active.filter { $0.kind == .onlineItem || !$0.hasPhysicalLocation }
        let totalCount = upcomingDated.count + nearbyUnlocked.count + onlineQueue.count
        let headline = totalCount == 0
            ? "Your weekly exp roundup is empty — snap a storefront or screenshot to begin."
            : "Your Weekly exp Roundup: \(upcomingDated.count) upcoming · \(nearbyUnlocked.count) nearby · \(onlineQueue.count) online"

        return WeeklyRoundupDigest(
            generatedAt: referenceDate,
            headline: headline,
            upcomingDated: upcomingDated,
            nearbyUnlocked: nearbyUnlocked,
            onlineQueue: onlineQueue
        )
    }
}
