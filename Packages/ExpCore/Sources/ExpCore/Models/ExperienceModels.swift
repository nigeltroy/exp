import Foundation

public struct GeoCoordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Great-circle Haversine distance in meters.
    public func distanceMeters(to other: GeoCoordinate) -> Double {
        let earthRadiusMeters = 6_371_000.0
        let lat1 = latitude * .pi / 180.0
        let lat2 = other.latitude * .pi / 180.0
        let deltaLat = (other.latitude - latitude) * .pi / 180.0
        let deltaLon = (other.longitude - longitude) * .pi / 180.0

        let sinLat = sin(deltaLat / 2.0)
        let sinLon = sin(deltaLon / 2.0)
        let haversine = sinLat * sinLat + cos(lat1) * cos(lat2) * sinLon * sinLon
        let clamped = min(1.0, max(0.0, haversine))
        let centralAngle = 2.0 * atan2(sqrt(clamped), sqrt(1.0 - clamped))
        return earthRadiusMeters * centralAngle
    }
}

public enum ExperienceCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case shopping
    case fashion
    case foodAndDrink
    case event
    case culture
    case outdoors
    case meetup
    case online
    case other

    public var displayName: String {
        switch self {
        case .shopping: return "Shopping"
        case .fashion: return "Fashion & Apparel"
        case .foodAndDrink: return "Food & Drink"
        case .event: return "Event"
        case .culture: return "Arts & Culture"
        case .outdoors: return "Outdoors"
        case .meetup: return "Meetup"
        case .online: return "Online"
        case .other: return "Experience"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .shopping: return "bag.fill"
        case .fashion: return "tshirt.fill"
        case .foodAndDrink: return "fork.knife"
        case .event: return "sparkles"
        case .culture: return "building.columns.fill"
        case .outdoors: return "leaf.fill"
        case .meetup: return "person.2.fill"
        case .online: return "globe"
        case .other: return "mappin"
        }
    }
}

public enum ExperienceKind: String, Codable, CaseIterable, Hashable, Sendable {
    case physicalPlace
    case datedEvent
    case onlineItem
    case plannedEvent
}

public enum ExperienceStatus: String, Codable, CaseIterable, Hashable, Sendable {
    case saved
    case scheduled
    case completed
    case snoozed
    case archived
}

public enum IngestionSourceType: String, Codable, CaseIterable, Hashable, Sendable {
    case cameraPhoto
    case screenshot
    case calendar
    case instagram
    case manual

    public var displayName: String {
        switch self {
        case .cameraPhoto: return "Camera Photo"
        case .screenshot: return "Screenshot"
        case .calendar: return "Calendar"
        case .instagram: return "Instagram"
        case .manual: return "Manual"
        }
    }
}

public struct ExperienceLocation: Codable, Hashable, Sendable {
    public var coordinate: GeoCoordinate
    public var address: String?
    public var neighborhood: String?
    public var city: String?
    public var mapItemIdentifier: String?

    public init(
        coordinate: GeoCoordinate,
        address: String? = nil,
        neighborhood: String? = nil,
        city: String? = nil,
        mapItemIdentifier: String? = nil
    ) {
        self.coordinate = coordinate
        self.address = address
        self.neighborhood = neighborhood
        self.city = city
        self.mapItemIdentifier = mapItemIdentifier
    }
}

public enum Weekday: Int, Codable, CaseIterable, Hashable, Sendable {
    case sunday = 1
    case monday = 2
    case tuesday = 3
    case wednesday = 4
    case thursday = 5
    case friday = 6
    case saturday = 7
}

public struct OpeningInterval: Codable, Hashable, Sendable {
    public var weekday: Weekday
    public var openMinuteOfDay: Int
    public var closeMinuteOfDay: Int

    public init(weekday: Weekday, openMinuteOfDay: Int, closeMinuteOfDay: Int) {
        self.weekday = weekday
        self.openMinuteOfDay = openMinuteOfDay
        self.closeMinuteOfDay = closeMinuteOfDay
    }

    public func contains(minuteOfDay: Int) -> Bool {
        minuteOfDay >= openMinuteOfDay && minuteOfDay < closeMinuteOfDay
    }
}

public struct OpeningHours: Codable, Hashable, Sendable {
    public var weeklyIntervals: [OpeningInterval]
    public var timeZoneIdentifier: String
    public var summaryText: String

    public init(
        weeklyIntervals: [OpeningInterval],
        timeZoneIdentifier: String = TimeZone.current.identifier,
        summaryText: String
    ) {
        self.weeklyIntervals = weeklyIntervals
        self.timeZoneIdentifier = timeZoneIdentifier
        self.summaryText = summaryText
    }

    public func isOpen(at date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        let components = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard
            let weekdayRaw = components.weekday,
            let weekday = Weekday(rawValue: weekdayRaw),
            let hour = components.hour,
            let minute = components.minute
        else {
            return false
        }
        let minuteOfDay = hour * 60 + minute
        return weeklyIntervals.contains { interval in
            interval.weekday == weekday && interval.contains(minuteOfDay: minuteOfDay)
        }
    }
}

public struct ScheduledOccurrence: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var startsAt: Date
    public var endsAt: Date?
    public var isConfirmedPlan: Bool
    public var notes: String?

    public init(
        id: UUID = UUID(),
        title: String,
        startsAt: Date,
        endsAt: Date? = nil,
        isConfirmedPlan: Bool = false,
        notes: String? = nil
    ) {
        self.id = id
        self.title = title
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.isConfirmedPlan = isConfirmedPlan
        self.notes = notes
    }

    public func isUpcoming(from referenceDate: Date, within windowSeconds: TimeInterval) -> Bool {
        let delta = startsAt.timeIntervalSince(referenceDate)
        return delta >= 0 && delta <= windowSeconds
    }
}

public struct HighlightedItem: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var priceText: String?
    public var detail: String?
    public var productURL: URL?

    public init(
        id: UUID = UUID(),
        name: String,
        priceText: String? = nil,
        detail: String? = nil,
        productURL: URL? = nil
    ) {
        self.id = id
        self.name = name
        self.priceText = priceText
        self.detail = detail
        self.productURL = productURL
    }
}

public struct SourceProvenance: Codable, Hashable, Sendable {
    public var sourceType: IngestionSourceType
    public var externalAssetID: String?
    public var capturedAt: Date?
    public var extractedAt: Date
    public var rawOCRSnippet: String?
    public var confidence: Double

    public init(
        sourceType: IngestionSourceType,
        externalAssetID: String? = nil,
        capturedAt: Date? = nil,
        extractedAt: Date = Date(),
        rawOCRSnippet: String? = nil,
        confidence: Double = 1.0
    ) {
        self.sourceType = sourceType
        self.externalAssetID = externalAssetID
        self.capturedAt = capturedAt
        self.extractedAt = extractedAt
        self.rawOCRSnippet = rawOCRSnippet
        self.confidence = confidence
    }
}
