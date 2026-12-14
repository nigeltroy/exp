import Foundation
import XCTest
@testable import ExpCore

final class RecommendationAndReminderTests: XCTestCase {
    private let engine = RecommendationEngine()
    private let planner = ReminderPlanner()
    private let referenceDate = Date(timeIntervalSince1970: 1_797_458_400) // Wed Dec 16 2026 14:00 PST

    func testProximityRecommendationSurfacesFurnitureStoreWhenUserEntersAreaA() {
        let fixtures = SampleExperienceFixtures.sampleSet(referenceDate: referenceDate)
        let areaACoord = GeoCoordinate(latitude: 49.2825, longitude: -123.1205)

        let recommendations = engine.recommend(
            from: fixtures,
            context: RecommendationContext(referenceDate: referenceDate, userLocation: areaACoord)
        )

        let furnitureRec = recommendations.first { $0.experience.title == "Nordic Oak Furniture" }
        XCTAssertNotNil(furnitureRec)
        XCTAssertEqual(furnitureRec?.triggerKind, .nearbyNow)
        XCTAssertTrue(furnitureRec?.reason.contains("Area A") == true)
    }

    func testFutureCalendarPlanUnlocksNearbyStoreBeforeUserArrives() {
        let furniture = SampleExperienceFixtures.furnitureStorefront(referenceDate: referenceDate)
        let farAwayHome = GeoCoordinate(latitude: 49.2000, longitude: -123.2000)
        let dinnerInAreaA = CalendarSlot(
            title: "Lunch with Alex",
            startsAt: referenceDate.addingTimeInterval(86_400),
            endsAt: referenceDate.addingTimeInterval(86_400 + 3_600),
            coordinate: GeoCoordinate(latitude: 49.2820, longitude: -123.1200)
        )

        let recommendations = engine.recommend(
            from: [furniture],
            context: RecommendationContext(
                referenceDate: referenceDate,
                userLocation: farAwayHome,
                plannedEvents: [dinnerInAreaA]
            )
        )

        XCTAssertEqual(recommendations.first?.triggerKind, .nearFuturePlan)
        XCTAssertTrue(recommendations.first?.reason.contains("Lunch with Alex") == true)
    }

    func testOnlineSlottingAvoidsBusyCalendarWindows() {
        let brand = SampleExperienceFixtures.clothingBrandScreenshot(referenceDate: referenceDate)
        let busyMeeting = CalendarSlot(
            title: "Design Review",
            startsAt: referenceDate.addingTimeInterval(1_800),
            endsAt: referenceDate.addingTimeInterval(7_200)
        )

        let slotted = engine.slotOnlineExperiences(
            from: [brand],
            context: RecommendationContext(referenceDate: referenceDate, plannedEvents: [busyMeeting])
        )

        XCTAssertEqual(slotted.count, 1)
        XCTAssertEqual(slotted.first?.triggerKind, .onlineDowntime)
        if let start = slotted.first?.suggestedStartDate {
            XCTAssertGreaterThanOrEqual(start, busyMeeting.endsAt)
        } else {
            XCTFail("Expected suggested start date for online slotting")
        }
    }

    func testDailyMorningDigestIncludesUpcomingDatedEventsOnly() {
        let fixtures = SampleExperienceFixtures.sampleSet(referenceDate: referenceDate)
        let prefs = ReminderPreferences(isDailyMorningDigestEnabled: true, morningHour: 8, morningMinute: 30)

        let payload = planner.buildDailyMorningReminder(
            from: fixtures,
            preferences: prefs,
            referenceDate: referenceDate,
            lookaheadDays: 3
        )

        XCTAssertNotNil(payload)
        XCTAssertEqual(payload?.hour, 8)
        XCTAssertEqual(payload?.minute, 30)
        XCTAssertEqual(payload?.experienceIDs.count, 1)
        XCTAssertTrue(payload?.title.contains("Kiln & Clay") == true)

        let disabledPrefs = ReminderPreferences(isDailyMorningDigestEnabled: false)
        XCTAssertNil(planner.buildDailyMorningReminder(from: fixtures, preferences: disabledPrefs, referenceDate: referenceDate))
    }

    func testGeofenceSelectionCapsAtApple20RegionLimitAndPrioritizesClosest() {
        let userLocation = GeoCoordinate(latitude: 49.2827, longitude: -123.1207)
        let manyPlaces = (0..<30).map { idx in
            Experience(
                title: "Place \(idx)",
                summary: "Spot \(idx)",
                category: .shopping,
                kind: .physicalPlace,
                location: ExperienceLocation(
                    coordinate: GeoCoordinate(latitude: 49.2827 + Double(idx) * 0.001, longitude: -123.1207),
                    neighborhood: "District \(idx)"
                ),
                provenance: SourceProvenance(sourceType: .manual)
            )
        }

        let targets = planner.selectGeofenceTargets(
            from: manyPlaces,
            userLocation: userLocation,
            preferences: ReminderPreferences(isLocationRemindersEnabled: true, geofenceRadiusMeters: 300)
        )

        XCTAssertEqual(targets.count, ReminderPlanner.maxManagedGeofences)
        XCTAssertLessThan(targets.count, 20)
        XCTAssertEqual(targets.first?.title, "Place 0")
    }

    func testWeeklyRoundupSummarizesAllThreeBuckets() {
        let fixtures = SampleExperienceFixtures.sampleSet(referenceDate: referenceDate)
        let digest = planner.buildWeeklyRoundup(
            from: fixtures,
            userLocation: GeoCoordinate(latitude: 49.2827, longitude: -123.1207),
            referenceDate: referenceDate
        )

        XCTAssertEqual(digest.upcomingDated.count, 1)
        XCTAssertEqual(digest.nearbyUnlocked.count, 3)
        XCTAssertEqual(digest.onlineQueue.count, 1)
        XCTAssertTrue(digest.plainTextSummary.contains("Weekly exp Roundup"))
    }
}
