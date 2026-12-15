import ExpCore
import XCTest
@testable import ExpApp

@MainActor
final class DetailAndImportViewModelTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 1_797_458_400)

    func testPhotoImportPreviewEditAndCommitFlowWithMocks() async throws {
        let repo = InMemoryExperienceRepository()
        let pipeline = PhotoIngestionPipeline(
            source: MockPhotoAssetSource(assets: MockPhotoAssetSource.canonicalExamples(referenceDate: referenceDate)),
            ocrRecognizer: MockOCRTextRecognizer.canonicalExamples(),
            repository: repo
        )
        let enricher = MockPlaceEnricher(resultsByName: [
            "nordic oak": PlaceEnrichmentResult(
                resolvedName: "Nordic Oak Furniture",
                address: "412 Maple Ave",
                neighborhood: "Area A",
                city: "Vancouver",
                coordinate: GeoCoordinate(latitude: 49.2827, longitude: -123.1207)
            ),
        ])
        let coordinator = ExperienceIngestionCoordinator(
            extractor: HeuristicFallbackExtractor(),
            placeEnricher: enricher
        )
        let importVM = PhotoImportViewModel(
            pipeline: pipeline,
            coordinator: coordinator,
            repository: repo
        )

        await importVM.scanRecentLibrary(
            preferences: IngestionPreferences(isCameraPhotosEnabled: true, isScreenshotsEnabled: true),
            userLocation: GeoCoordinate(latitude: 49.2827, longitude: -123.1207)
        )

        XCTAssertEqual(importVM.pendingPreviews.count, 2)
        let furniturePreview = try XCTUnwrap(importVM.pendingPreviews.first { $0.provenance.sourceType == .cameraPhoto })

        importVM.updatePreview(
            id: furniturePreview.id,
            edit: PhotoImportViewModel.PreviewEdit(
                title: "Nordic Oak Furniture",
                category: .shopping,
                neighborhood: "Area A",
                hoursSummary: "Tue-Sun 10:00 AM - 7:00 PM",
                keywordsCSV: "furniture, area a, oak, decor"
            )
        )

        let saved = await importVM.commitPreview(id: furniturePreview.id)
        XCTAssertEqual(saved?.title, "Nordic Oak Furniture")
        XCTAssertEqual(saved?.location?.neighborhood, "Area A")

        let storedAll = try await repo.fetchAll()
        XCTAssertEqual(storedAll.count, 1)
    }

    func testCalendarSchedulingServiceRecordsVisit() async throws {
        let calendarService = MockCalendarService(accessGranted: true)
        let furniture = SampleExperienceFixtures.furnitureStorefront(referenceDate: referenceDate)

        let eventID = try await calendarService.scheduleExperience(
            furniture,
            startDate: referenceDate.addingTimeInterval(86_400),
            durationMinutes: 60
        )
        XCTAssertFalse(eventID.isEmpty)

        let records = await calendarService.scheduledRecords
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.title, "Nordic Oak Furniture")
    }
}
