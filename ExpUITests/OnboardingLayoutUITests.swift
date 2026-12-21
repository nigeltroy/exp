import XCTest

/// Every onboarding step's bottom button sits fully on screen, above the home indicator.
/// Caught the "Continue" and "Go to my map" buttons running off the bottom on steps 1 and 6.
final class OnboardingLayoutUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testBottomButtonIsOnScreenOnEveryStep() throws {
        // Steps reached by tapping through (the sheet arrives from Welcome), and steps opened directly.
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "NO", "-uitest.onboardingStep", "0"]
        app.launch()
        app.buttons["Get started"].tap()
        assertButtonOnScreen(app, "Continue", step: 1)
        app.buttons["Continue"].tap()
        assertButtonOnScreen(app, "Continue", step: 2)
        app.terminate()

        for (step, label) in [(1, "Continue"), (2, "Continue"), (6, "Go to my map")] {
            let direct = XCUIApplication()
            direct.launchArguments += ["-onboarding.completed", "NO", "-uitest.onboardingStep", "\(step)"]
            direct.launch()
            assertButtonOnScreen(direct, label, step: step)
            direct.terminate()
        }
    }

    private func assertButtonOnScreen(_ app: XCUIApplication, _ label: String, step: Int) {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "No \(label) on step \(step)")
        sleep(1) // let the sheet and entrance settle
        let screen = app.windows.firstMatch.frame
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Onboarding step \(step) – bottom button"
        attachment.lifetime = .keepAlways
        add(attachment)
        // 34 pt home-indicator inset on Face ID iPhones; the button must end above it.
        XCTAssertLessThanOrEqual(button.frame.maxY, screen.maxY - 34,
                                 "\(label) on step \(step) runs under the home indicator: \(button.frame) in \(screen)")
        XCTAssertGreaterThan(button.frame.height, 40, "\(label) on step \(step) is squashed: \(button.frame)")
    }
}
