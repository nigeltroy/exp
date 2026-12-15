import ExpCore
import SwiftUI
import XCTest
@testable import ExpApp

@MainActor
final class DetailAndImportScreenshotTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 1_797_458_400)

    func testCaptureDetailCardScreenshots() {
        let calendarService = MockCalendarService(accessGranted: true)

        // Example 1: Closed Furniture Storefront Detail Card
        let furniture = SampleExperienceFixtures.furnitureStorefront(referenceDate: referenceDate)
        let furnitureSheet = ExperienceDetailSheet(
            experience: furniture,
            distanceMeters: 210,
            referenceDate: referenceDate,
            calendarService: calendarService,
            onKeywordTap: { _ in },
            onStatusChange: { _ in }
        )
        SimulatorScreenshotHelper.capture(
            furnitureSheet,
            named: "05-detail-furniture-store",
            interfaceStyle: .light,
            settleSeconds: 0.6,
            testCase: self
        )

        // Example 2: Instagram Clothing Brand Detail Card
        let brand = SampleExperienceFixtures.clothingBrandScreenshot(referenceDate: referenceDate)
        let brandSheet = ExperienceDetailSheet(
            experience: brand,
            distanceMeters: nil,
            referenceDate: referenceDate,
            calendarService: calendarService,
            onKeywordTap: { _ in },
            onStatusChange: { _ in }
        )
        SimulatorScreenshotHelper.capture(
            brandSheet,
            named: "06-detail-clothing-brand",
            interfaceStyle: .light,
            settleSeconds: 0.6,
            testCase: self
        )
    }

    func testCapturePhotoImportPreviewScreenshot() async {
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
        let coordinator = ExperienceIngestionCoordinator(extractor: HeuristicFallbackExtractor(), placeEnricher: enricher)
        let importVM = PhotoImportViewModel(pipeline: pipeline, coordinator: coordinator, repository: repo)
        await importVM.scanRecentLibrary(
            preferences: IngestionPreferences(),
            userLocation: GeoCoordinate(latitude: 49.2827, longitude: -123.1207)
        )

        let importSheet = PhotoImportSheet(
            viewModel: importVM,
            preferences: IngestionPreferences(),
            userLocation: GeoCoordinate(latitude: 49.2827, longitude: -123.1207),
            onExperienceSaved: { _ in }
        )
        SimulatorScreenshotHelper.capture(
            importSheet,
            named: "07-photo-import-preview",
            interfaceStyle: .light,
            settleSeconds: 0.6,
            testCase: self
        )
    }
}
