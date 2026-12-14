import Foundation
import XCTest
@testable import ExpCore

final class SearchEngineTests: XCTestCase {
    private let engine = ExperienceSearchEngine()
    private let referenceDate = Date(timeIntervalSince1970: 1_797_458_400) // Wed Dec 16 2026 14:00 PST

    func testExample1FurnitureAndNeighborhoodAreaASearch() {
        let fixtures = SampleExperienceFixtures.sampleSet(referenceDate: referenceDate)

        // Searching "furniture" returns the storefront furniture shop first
        let furnitureResults = engine.search(fixtures, query: SearchQuery(text: "furniture", referenceDate: referenceDate))
        XCTAssertEqual(furnitureResults.first?.experience.title, "Nordic Oak Furniture")
        XCTAssertEqual(furnitureResults.count, 1)

        // Searching "Area A" returns places in neighborhood Area A
        let areaAResults = engine.search(fixtures, query: SearchQuery(text: "Area A", referenceDate: referenceDate))
        let titles = Set(areaAResults.map(\.experience.title))
        XCTAssertTrue(titles.contains("Nordic Oak Furniture"))
        XCTAssertTrue(titles.contains("Solstice Coffee Roasters"))
        XCTAssertFalse(titles.contains("Kuro Atelier — Heavyweight Boxy T-Shirt"))
    }

    func testExample2ClothingTShirtAndBrandSearch() {
        let fixtures = SampleExperienceFixtures.sampleSet(referenceDate: referenceDate)

        for term in ["clothing", "tshirt", "t-shirt", "Kuro Atelier", "boxy tee"] {
            let results = engine.search(fixtures, query: SearchQuery(text: term, referenceDate: referenceDate))
            XCTAssertEqual(
                results.first?.experience.brandOrVenueName,
                "Kuro Atelier",
                "Expected Kuro Atelier for search term: \(term)"
            )
        }
    }

    func testLensFilteringNearbyUpcomingAndOnline() {
        let fixtures = SampleExperienceFixtures.sampleSet(referenceDate: referenceDate)
        let userCoord = GeoCoordinate(latitude: 49.2825, longitude: -123.1200)

        let nearby = engine.search(
            fixtures,
            query: SearchQuery(lens: .nearby, userLocation: userCoord, referenceDate: referenceDate)
        )
        XCTAssertTrue(nearby.allSatisfy { $0.experience.hasPhysicalLocation })
        XCTAssertEqual(nearby.first?.experience.title, "Nordic Oak Furniture")

        let upcoming = engine.search(
            fixtures,
            query: SearchQuery(lens: .upcoming, referenceDate: referenceDate)
        )
        XCTAssertEqual(upcoming.map(\.experience.title), ["Kiln & Clay Weekend Pop-Up"])

        let online = engine.search(
            fixtures,
            query: SearchQuery(lens: .online, referenceDate: referenceDate)
        )
        XCTAssertEqual(online.map(\.experience.brandOrVenueName), ["Kuro Atelier"])
    }

    func testOpenNowAndRadiusFilters() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "America/Vancouver"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let mondayAfternoon = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 14, minute: 0))
        )

        let fixtures = SampleExperienceFixtures.sampleSet(referenceDate: mondayAfternoon)
        let openOnMonday = engine.search(
            fixtures,
            query: SearchQuery(neighborhood: "Area A", onlyOpenNow: true, referenceDate: mondayAfternoon)
        )
        // Nordic Oak Furniture is closed on Mondays; Solstice Coffee Roasters is open daily
        XCTAssertEqual(openOnMonday.map(\.experience.title), ["Solstice Coffee Roasters"])

        let userCoord = GeoCoordinate(latitude: 49.2827, longitude: -123.1207)
        let within200m = engine.search(
            fixtures,
            query: SearchQuery(userLocation: userCoord, maxDistanceMeters: 200, referenceDate: referenceDate)
        )
        XCTAssertEqual(within200m.map(\.experience.title), ["Nordic Oak Furniture"])
    }

    func testKeywordNormalizerHandlesDiacriticsAndPlurals() {
        let tokens = KeywordNormalizer.tokenize("Café T-Shirts & Chairs")
        XCTAssertTrue(tokens.contains("cafe"))
        XCTAssertTrue(tokens.contains("tshirt"))
        XCTAssertTrue(tokens.contains("chair"))
    }
}
