import Foundation

public enum ExperienceRepositoryError: Error, Equatable, Sendable {
    case notFound(UUID)
}

public protocol ExperienceRepository: Sendable {
    func fetchAll() async throws -> [Experience]
    func fetch(id: UUID) async throws -> Experience?
    func fetchByExternalAssetID(_ assetID: String) async throws -> Experience?
    func upsert(_ experience: Experience) async throws
    func updateStatus(id: UUID, status: ExperienceStatus, updatedAt: Date) async throws
    func delete(id: UUID) async throws
    func containsExternalAssetID(_ assetID: String) async throws -> Bool
}

public extension ExperienceRepository {
    func containsExternalAssetID(_ assetID: String) async throws -> Bool {
        try await fetchByExternalAssetID(assetID) != nil
    }
}

/// Deterministic actor-backed repository for unit tests, mock sources, and SwiftUI previews.
public actor InMemoryExperienceRepository: ExperienceRepository {
    private var storage: [UUID: Experience] = [:]

    public init(seed: [Experience] = []) {
        for item in seed {
            storage[item.id] = item
        }
    }

    public func fetchAll() async throws -> [Experience] {
        storage.values.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.title < rhs.title
        }
    }

    public func fetch(id: UUID) async throws -> Experience? {
        storage[id]
    }

    public func fetchByExternalAssetID(_ assetID: String) async throws -> Experience? {
        storage.values.first { $0.provenance.externalAssetID == assetID }
    }

    public func upsert(_ experience: Experience) async throws {
        if let assetID = experience.provenance.externalAssetID,
           let existing = storage.values.first(where: { $0.provenance.externalAssetID == assetID && $0.id != experience.id }) {
            storage.removeValue(forKey: existing.id)
        }
        storage[experience.id] = experience
    }

    public func updateStatus(id: UUID, status: ExperienceStatus, updatedAt: Date) async throws {
        guard var existing = storage[id] else {
            throw ExperienceRepositoryError.notFound(id)
        }
        existing.status = status
        existing.updatedAt = updatedAt
        storage[id] = existing
    }

    public func delete(id: UUID) async throws {
        storage.removeValue(forKey: id)
    }
}

/// Canonical sample fixtures representing the core user journeys.
public enum SampleExperienceFixtures: Sendable {
    public static func sampleSet(referenceDate: Date = Date()) -> [Experience] {
        [
            furnitureStorefront(referenceDate: referenceDate),
            clothingBrandScreenshot(referenceDate: referenceDate),
            weekendCeramicPopUp(referenceDate: referenceDate),
            neighborhoodRoastery(referenceDate: referenceDate),
        ]
    }

    public static func furnitureStorefront(referenceDate: Date = Date()) -> Experience {
        let intervals = [Weekday.tuesday, .wednesday, .thursday, .friday, .saturday, .sunday].map {
            OpeningInterval(weekday: $0, openMinuteOfDay: 10 * 60, closeMinuteOfDay: 19 * 60)
        }
        return Experience(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111") ?? UUID(),
            title: "Nordic Oak Furniture",
            brandOrVenueName: "Nordic Oak Furniture",
            summary: "Mid-century solid oak furniture and lighting showroom spotted while walking past after hours.",
            category: .shopping,
            kind: .physicalPlace,
            status: .saved,
            location: ExperienceLocation(
                coordinate: GeoCoordinate(latitude: 49.2827, longitude: -123.1207),
                address: "412 Maple Ave",
                neighborhood: "Area A",
                city: "Vancouver"
            ),
            openingHours: OpeningHours(
                weeklyIntervals: intervals,
                timeZoneIdentifier: "America/Vancouver",
                summaryText: "Tue–Sun 10:00 AM – 7:00 PM"
            ),
            keywords: ["furniture", "oak", "home", "decor", "lighting", "area a", "nordic oak furniture"],
            provenance: SourceProvenance(
                sourceType: .cameraPhoto,
                externalAssetID: "mock-photo-furniture-001",
                capturedAt: referenceDate.addingTimeInterval(-86_400),
                extractedAt: referenceDate,
                rawOCRSnippet: "NORDIC OAK FURNITURE · TUE-SUN 10-7"
            ),
            createdAt: referenceDate.addingTimeInterval(-86_400),
            updatedAt: referenceDate
        )
    }

    public static func clothingBrandScreenshot(referenceDate: Date = Date()) -> Experience {
        Experience(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222") ?? UUID(),
            title: "Kuro Atelier — Heavyweight Boxy T-Shirt",
            brandOrVenueName: "Kuro Atelier",
            summary: "Minimalist Japanese-inspired clothing label featuring 320gsm heavyweight boxy cotton tees.",
            category: .fashion,
            kind: .onlineItem,
            status: .saved,
            location: nil,
            highlightedItems: [
                HighlightedItem(
                    name: "Heavyweight Boxy T-Shirt",
                    priceText: "$68",
                    detail: "320gsm combed cotton in washed charcoal",
                    productURL: URL(string: "https://kuroatelier.example.com/products/heavyweight-boxy-tee")
                ),
            ],
            keywords: ["clothing", "tshirt", "t-shirt", "tee", "fashion", "apparel", "kuro atelier", "heavyweight boxy"],
            websiteURL: URL(string: "https://kuroatelier.example.com"),
            provenance: SourceProvenance(
                sourceType: .screenshot,
                externalAssetID: "mock-screenshot-ig-002",
                capturedAt: referenceDate.addingTimeInterval(-43_200),
                extractedAt: referenceDate,
                rawOCRSnippet: "@kuroatelier · Restocked: Heavyweight Boxy T-Shirt · Shop Now"
            ),
            createdAt: referenceDate.addingTimeInterval(-43_200),
            updatedAt: referenceDate.addingTimeInterval(-100)
        )
    }

    public static func weekendCeramicPopUp(referenceDate: Date = Date()) -> Experience {
        let startsAt = referenceDate.addingTimeInterval(2 * 86_400)
        return Experience(
            id: UUID(uuidString: "33333333-3333-3333-3333-333333333333") ?? UUID(),
            title: "Kiln & Clay Weekend Pop-Up",
            brandOrVenueName: "Kiln & Clay Studio",
            summary: "Local stoneware pottery market with live wheel throwing and espresso bar.",
            category: .event,
            kind: .datedEvent,
            status: .saved,
            location: ExperienceLocation(
                coordinate: GeoCoordinate(latitude: 49.2685, longitude: -123.1012),
                address: "88 E 5th Ave",
                neighborhood: "Mount Pleasant",
                city: "Vancouver"
            ),
            occurrences: [
                ScheduledOccurrence(
                    title: "Saturday Studio Market",
                    startsAt: startsAt,
                    endsAt: startsAt.addingTimeInterval(6 * 3_600),
                    isConfirmedPlan: false,
                    notes: "Free entry before noon"
                ),
            ],
            keywords: ["pottery", "ceramics", "pop-up", "market", "mount pleasant", "weekend", "event"],
            provenance: SourceProvenance(
                sourceType: .screenshot,
                externalAssetID: "mock-screenshot-event-003",
                capturedAt: referenceDate.addingTimeInterval(-7_200),
                extractedAt: referenceDate,
                rawOCRSnippet: "KILN & CLAY POP-UP · MOUNT PLEASANT"
            ),
            createdAt: referenceDate.addingTimeInterval(-7_200),
            updatedAt: referenceDate.addingTimeInterval(-200)
        )
    }

    public static func neighborhoodRoastery(referenceDate: Date = Date()) -> Experience {
        let intervals = Weekday.allCases.map {
            OpeningInterval(weekday: $0, openMinuteOfDay: 7 * 60 + 30, closeMinuteOfDay: 17 * 60)
        }
        return Experience(
            id: UUID(uuidString: "44444444-4444-4444-4444-444444444444") ?? UUID(),
            title: "Solstice Coffee Roasters",
            brandOrVenueName: "Solstice Coffee Roasters",
            summary: "Small-batch pour-over bar and bakery tucked behind the bookstore courtyard.",
            category: .foodAndDrink,
            kind: .physicalPlace,
            status: .saved,
            location: ExperienceLocation(
                coordinate: GeoCoordinate(latitude: 49.2804, longitude: -123.1162),
                address: "119 Courtyard Ln",
                neighborhood: "Area A",
                city: "Vancouver"
            ),
            openingHours: OpeningHours(
                weeklyIntervals: intervals,
                timeZoneIdentifier: "America/Vancouver",
                summaryText: "Daily 7:30 AM – 5:00 PM"
            ),
            keywords: ["coffee", "cafe", "roastery", "pour-over", "bakery", "area a", "solstice"],
            provenance: SourceProvenance(
                sourceType: .cameraPhoto,
                externalAssetID: "mock-photo-coffee-004",
                capturedAt: referenceDate.addingTimeInterval(-172_800),
                extractedAt: referenceDate
            ),
            createdAt: referenceDate.addingTimeInterval(-172_800),
            updatedAt: referenceDate.addingTimeInterval(-300)
        )
    }
}
