import ExpCore
import XCTest
@testable import ExpApp

@MainActor
final class SwiftDataExperienceRepositoryTests: XCTestCase {
    func testSwiftDataPersistenceRoundTripAndDeduplication() async throws {
        let container = try SwiftDataExperienceRepository.makeDefaultContainer(inMemory: true)
        let repository = SwiftDataExperienceRepository(container: container)
        let now = Date(timeIntervalSince1970: 1_797_280_000)

        let furniture = SampleExperienceFixtures.furnitureStorefront(referenceDate: now)
        let brand = SampleExperienceFixtures.clothingBrandScreenshot(referenceDate: now)

        try await repository.upsert(furniture)
        try await repository.upsert(brand)

        let all = try await repository.fetchAll()
        XCTAssertEqual(all.count, 2)

        let loadedFurniture = try await repository.fetch(id: furniture.id)
        XCTAssertEqual(loadedFurniture?.title, "Nordic Oak Furniture")
        XCTAssertEqual(loadedFurniture?.location?.neighborhood, "Area A")
        XCTAssertEqual(loadedFurniture?.openingHours?.summaryText, "Tue–Sun 10:00 AM – 7:00 PM")

        let loadedByAsset = try await repository.fetchByExternalAssetID("mock-screenshot-ig-002")
        XCTAssertEqual(loadedByAsset?.brandOrVenueName, "Kuro Atelier")
        XCTAssertEqual(loadedByAsset?.highlightedItems.first?.name, "Heavyweight Boxy T-Shirt")

        try await repository.updateStatus(id: furniture.id, status: .scheduled, updatedAt: now.addingTimeInterval(300))
        let scheduledFurniture = try await repository.fetch(id: furniture.id)
        XCTAssertEqual(scheduledFurniture?.status, .scheduled)

        try await repository.delete(id: brand.id)
        let remaining = try await repository.fetchAll()
        XCTAssertEqual(remaining.count, 1)
    }
}
