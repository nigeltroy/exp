import ExpCore
import XCTest
@testable import ExpApp

@MainActor
final class ExperienceMapViewModelTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 1_797_458_400)

    func testLoadAndSearchFiltersPhysicalPinsAndOnlineMatches() async {
        let repo = InMemoryExperienceRepository(seed: SampleExperienceFixtures.sampleSet(referenceDate: referenceDate))
        let viewModel = ExperienceMapViewModel(
            repository: repo,
            referenceDateProvider: { self.referenceDate }
        )

        await viewModel.load()
        XCTAssertEqual(viewModel.allExperiences.count, 4)
        XCTAssertEqual(viewModel.mapPins.count, 3)
        XCTAssertEqual(viewModel.onlineMatches.count, 1)

        // Example 1: furniture search focuses map pin
        viewModel.searchText = "furniture"
        XCTAssertEqual(viewModel.matches.map(\.experience.title), ["Nordic Oak Furniture"])
        XCTAssertEqual(viewModel.mapPins.count, 1)

        // Example 2: tshirt search surfaces online brand cleanly without fake map pins
        viewModel.searchText = "tshirt"
        XCTAssertEqual(viewModel.matches.first?.experience.brandOrVenueName, "Kuro Atelier")
        XCTAssertTrue(viewModel.mapPins.isEmpty)
        XCTAssertEqual(viewModel.onlineMatches.count, 1)
    }

    func testLensCategoryAndKeywordFiltering() async {
        let repo = InMemoryExperienceRepository(seed: SampleExperienceFixtures.sampleSet(referenceDate: referenceDate))
        let viewModel = ExperienceMapViewModel(
            repository: repo,
            referenceDateProvider: { self.referenceDate }
        )
        await viewModel.load()

        viewModel.selectedLens = .upcoming
        XCTAssertEqual(viewModel.matches.map(\.experience.title), ["Kiln & Clay Weekend Pop-Up"])

        viewModel.applyKeywordFilter("Area A")
        XCTAssertEqual(viewModel.selectedLens, .all)
        XCTAssertEqual(viewModel.matches.count, 2)

        if let first = viewModel.matches.first?.experience {
            viewModel.select(first)
            XCTAssertEqual(viewModel.selectedExperience?.id, first.id)
        } else {
            XCTFail("Expected at least one match in Area A")
        }

        viewModel.clearFilters()
        XCTAssertEqual(viewModel.activeFilterCount, 0)
        XCTAssertEqual(viewModel.matches.count, 4)
    }
}
