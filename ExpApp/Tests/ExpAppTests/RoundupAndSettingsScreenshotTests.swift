import ExpCore
import SwiftUI
import XCTest
@testable import ExpApp

@MainActor
final class RoundupAndSettingsScreenshotTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 1_797_458_400)

    func testCaptureRoundupAndSettingsScreenshots() throws {
        let fixtures = SampleExperienceFixtures.sampleSet(referenceDate: referenceDate)
        let userCoord = GeoCoordinate(latitude: 49.2825, longitude: -123.1200)
        let plannedEvents = [
            CalendarSlot(
                title: "Coffee with Jordan",
                startsAt: referenceDate.addingTimeInterval(7_200),
                endsAt: referenceDate.addingTimeInterval(10_800),
                coordinate: userCoord
            ),
        ]

        let roundupView = RoundupSheetView(
            experiences: fixtures,
            userLocation: userCoord,
            plannedEvents: plannedEvents,
            referenceDate: referenceDate,
            onSelectExperience: { _ in }
        )
        SimulatorScreenshotHelper.capture(
            roundupView,
            named: "08-today-weekly-roundup",
            interfaceStyle: .light,
            settleSeconds: 0.6,
            testCase: self
        )

        let suiteName = "exp.settings.shot.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferencesStore(defaults: defaults, secretStore: InMemorySecretStore())

        let settingsView = SettingsView(preferences: preferences, onRemindersChanged: {})
        SimulatorScreenshotHelper.capture(
            settingsView,
            named: "09-settings-privacy-light",
            interfaceStyle: .light,
            settleSeconds: 0.6,
            testCase: self
        )
        SimulatorScreenshotHelper.capture(
            settingsView,
            named: "10-settings-privacy-dark",
            interfaceStyle: .dark,
            settleSeconds: 0.6,
            testCase: self
        )
    }
}
