import ExpCore
import SwiftUI
import XCTest
@testable import ExpApp

@MainActor
final class MapScreenshotTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 1_797_458_400)

    func testCaptureMapPrimaryLightDarkAndSearchStates() async {
        let repo = InMemoryExperienceRepository(seed: SampleExperienceFixtures.sampleSet(referenceDate: referenceDate))
        let viewModel = ExperienceMapViewModel(
            repository: repo,
            referenceDateProvider: { self.referenceDate }
        )
        await viewModel.load()

        let mapView = ExperienceMapView(
            viewModel: viewModel,
            onOpenImport: {},
            onOpenRoundup: {},
            onOpenSettings: {}
        )

        SimulatorScreenshotHelper.capture(
            mapView,
            named: "01-map-home-light",
            interfaceStyle: .light,
            settleSeconds: 1.0,
            testCase: self
        )

        SimulatorScreenshotHelper.capture(
            mapView,
            named: "02-map-home-dark",
            interfaceStyle: .dark,
            settleSeconds: 0.8,
            testCase: self
        )

        viewModel.searchText = "furniture"
        if let furniture = viewModel.matches.first?.experience {
            viewModel.select(furniture)
        }
        SimulatorScreenshotHelper.capture(
            mapView,
            named: "03-map-search-furniture",
            interfaceStyle: .light,
            settleSeconds: 0.8,
            testCase: self
        )

        viewModel.clearFilters()
        viewModel.selectedLens = .online
        SimulatorScreenshotHelper.capture(
            mapView,
            named: "04-map-lens-online",
            interfaceStyle: .light,
            settleSeconds: 0.6,
            testCase: self
        )
    }
}
