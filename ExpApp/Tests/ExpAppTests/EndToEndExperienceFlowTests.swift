import ExpCore
import XCTest
@testable import ExpApp

@MainActor
final class EndToEndExperienceFlowTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 1_797_458_400)

    private struct E2EHarness {
        let container: AppContainer
        let repository: SwiftDataExperienceRepository
        let calendar: MockCalendarService
        let proximity: MockProximityMonitoringService
        let notifications: MockNotificationScheduler
        let defaults: UserDefaults
        let suiteName: String
    }

    func testFullEndToEndMockWorkflowForExamples1And2() async throws {
        let harness = try makeHarness()
        defer { harness.defaults.removePersistentDomain(forName: harness.suiteName) }

        // 1. Ingest mock storefront photo (Example 1) & IG clothing screenshot (Example 2)
        let importVM = harness.container.makePhotoImportViewModel()
        await importVM.scanRecentLibrary(
            preferences: harness.container.preferences.ingestion,
            userLocation: GeoCoordinate(latitude: 49.2827, longitude: -123.1207)
        )
        XCTAssertEqual(importVM.pendingPreviews.count, 2)

        for preview in importVM.pendingPreviews {
            let saved = await importVM.commitPreview(id: preview.id)
            XCTAssertNotNil(saved)
        }

        // Seed a dated weekend pop-up to verify daily morning reminder scheduling
        try await harness.repository.upsert(SampleExperienceFixtures.weekendCeramicPopUp(referenceDate: referenceDate))
        await harness.container.mapViewModel.load()
        await harness.container.syncRemindersAndGeofences(referenceDate: referenceDate)

        // 2. Verify Example 1 search ("furniture") + calendar scheduling
        harness.container.mapViewModel.searchText = "furniture"
        let furnitureMatch = try XCTUnwrap(harness.container.mapViewModel.matches.first?.experience)
        XCTAssertEqual(furnitureMatch.location?.neighborhood, "Area A")

        let eventID = try await harness.calendar.scheduleExperience(
            furnitureMatch,
            startDate: referenceDate.addingTimeInterval(86_400),
            durationMinutes: 60
        )
        XCTAssertFalse(eventID.isEmpty)

        // 3. Verify Example 2 search ("tshirt")
        harness.container.mapViewModel.searchText = "tshirt"
        let brandMatch = try XCTUnwrap(harness.container.mapViewModel.matches.first?.experience)
        XCTAssertEqual(brandMatch.category, .fashion)

        // 4. Verify dynamic geofences & daily morning + weekly roundup notifications
        XCTAssertEqual(harness.proximity.latestTargets.count, 2)
        let scheduledMorning = await harness.notifications.latestDailyReminder
        XCTAssertNotNil(scheduledMorning)
        let scheduledWeekly = await harness.notifications.latestWeeklyDigest
        XCTAssertEqual(scheduledWeekly?.onlineQueue.count, 1)
    }

    private func makeHarness() throws -> E2EHarness {
        let modelContainer = try SwiftDataExperienceRepository.makeDefaultContainer(inMemory: true)
        let repository = SwiftDataExperienceRepository(container: modelContainer)
        let secrets = InMemorySecretStore()
        let suiteName = "exp.e2e.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))

        let preferences = AppPreferencesStore(defaults: defaults, secretStore: secrets)
        preferences.aiConfiguration = AIConfiguration(provider: .heuristicOffline)
        preferences.ingestion = IngestionPreferences(isCameraPhotosEnabled: true, isScreenshotsEnabled: true)

        let mockPhotos = MockPhotoAssetSource(assets: MockPhotoAssetSource.canonicalExamples(referenceDate: referenceDate))
        let mockEnricher = MockPlaceEnricher(resultsByName: [
            "nordic oak": PlaceEnrichmentResult(
                resolvedName: "Nordic Oak Furniture",
                address: "412 Maple Ave",
                neighborhood: "Area A",
                city: "Vancouver",
                coordinate: GeoCoordinate(latitude: 49.2827, longitude: -123.1207)
            ),
        ])
        let calendar = MockCalendarService(accessGranted: true)
        let proximity = MockProximityMonitoringService()
        let notifications = MockNotificationScheduler()

        let container = AppContainer(
            repository: repository,
            secretStore: secrets,
            preferences: preferences,
            photoSource: mockPhotos,
            ocrRecognizer: MockOCRTextRecognizer.canonicalExamples(),
            placeEnricher: mockEnricher,
            calendarService: calendar,
            proximityService: proximity,
            notificationScheduler: notifications
        )
        return E2EHarness(
            container: container,
            repository: repository,
            calendar: calendar,
            proximity: proximity,
            notifications: notifications,
            defaults: defaults,
            suiteName: suiteName
        )
    }
}
