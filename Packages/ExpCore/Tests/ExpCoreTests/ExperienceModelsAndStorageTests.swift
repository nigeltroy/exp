import Foundation
import XCTest
@testable import ExpCore

final class ExperienceModelsAndStorageTests: XCTestCase {
    func testGeoCoordinateDistanceCalculation() {
        let downtown = GeoCoordinate(latitude: 49.2827, longitude: -123.1207)
        let nearby = GeoCoordinate(latitude: 49.2804, longitude: -123.1162)

        XCTAssertEqual(downtown.distanceMeters(to: downtown), 0, accuracy: 0.001)
        let meters = downtown.distanceMeters(to: nearby)
        XCTAssertGreaterThan(meters, 350)
        XCTAssertLessThan(meters, 500)
    }

    func testOpeningHoursEvaluation() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "America/Vancouver"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        let furniture = SampleExperienceFixtures.furnitureStorefront()
        let hours = try XCTUnwrap(furniture.openingHours)

        // Wednesday 2026-12-16 at 14:00 (open: Tue-Sun 10-19)
        let wednesdayOpen = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 14, minute: 0)))
        XCTAssertTrue(hours.isOpen(at: wednesdayOpen))

        // Monday 2026-12-14 at 14:00 (closed on Mondays)
        let mondayClosed = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 14, minute: 0)))
        XCTAssertFalse(hours.isOpen(at: mondayClosed))

        // Wednesday at 20:30 (closed after 19:00)
        let wednesdayEvening = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 20, minute: 30)))
        XCTAssertFalse(hours.isOpen(at: wednesdayEvening))
    }

    func testInMemoryRepositoryCRUDAndExternalAssetDeduplication() async throws {
        let now = Date(timeIntervalSince1970: 1_797_280_000)
        let repo = InMemoryExperienceRepository()
        let furniture = SampleExperienceFixtures.furnitureStorefront(referenceDate: now)
        let brand = SampleExperienceFixtures.clothingBrandScreenshot(referenceDate: now)

        try await repo.upsert(furniture)
        try await repo.upsert(brand)

        let all = try await repo.fetchAll()
        XCTAssertEqual(all.count, 2)
        let hasFurnitureAsset = try await repo.containsExternalAssetID("mock-photo-furniture-001")
        XCTAssertTrue(hasFurnitureAsset)

        let fetchedBrand = try await repo.fetchByExternalAssetID("mock-screenshot-ig-002")
        XCTAssertEqual(fetchedBrand?.brandOrVenueName, "Kuro Atelier")
        XCTAssertEqual(fetchedBrand?.highlightedItems.first?.name, "Heavyweight Boxy T-Shirt")

        // Deduplicating an updated extraction with the same externalAssetID but new UUID
        var reExtracted = furniture
        reExtracted.id = UUID()
        reExtracted.summary = "Updated description from newer extraction"
        try await repo.upsert(reExtracted)

        let afterDedup = try await repo.fetchAll()
        XCTAssertEqual(afterDedup.count, 2)
        let fetchedReExtracted = try await repo.fetch(id: reExtracted.id)
        XCTAssertEqual(fetchedReExtracted?.summary, "Updated description from newer extraction")

        // Status transition
        try await repo.updateStatus(id: brand.id, status: .completed, updatedAt: now.addingTimeInterval(60))
        let updatedBrand = try await repo.fetch(id: brand.id)
        XCTAssertEqual(updatedBrand?.status, .completed)

        // Delete
        try await repo.delete(id: brand.id)
        let deletedBrand = try await repo.fetch(id: brand.id)
        XCTAssertNil(deletedBrand)
    }

    func testNextUpcomingOccurrenceSelection() {
        let now = Date(timeIntervalSince1970: 1_797_280_000)
        let past = ScheduledOccurrence(title: "Past", startsAt: now.addingTimeInterval(-3_600))
        let soon = ScheduledOccurrence(title: "Soon", startsAt: now.addingTimeInterval(7_200))
        let later = ScheduledOccurrence(title: "Later", startsAt: now.addingTimeInterval(86_400))

        let experience = Experience(
            title: "Gallery Week",
            summary: "Multi-day art showcase",
            category: .culture,
            kind: .datedEvent,
            occurrences: [later, past, soon],
            provenance: SourceProvenance(sourceType: .manual)
        )

        XCTAssertEqual(experience.nextUpcomingOccurrence(from: now)?.title, "Soon")
    }
}
