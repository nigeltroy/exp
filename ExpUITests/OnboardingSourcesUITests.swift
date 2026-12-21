import XCTest

/// Step 3 of onboarding: choosing photo access again once iOS has been answered, and the Camera location tip.
final class OnboardingSourcesUITests: XCTestCase {
    func testPhotosCardAsksForLevelAndShowsCameraLocationTip() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "NO"]
        app.launch()

        app.buttons["Get started"].tap()
        XCTAssertTrue(app.staticTexts["How exp. works"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Skip"].exists, "Onboarding has no Skip")
        app.buttons["Continue"].firstMatch.tap()
        app.buttons["Continue"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Where do your experiences come from?"].waitForExistence(timeout: 5))

        let photos = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Photos'")).firstMatch
        XCTAssertTrue(photos.waitForExistence(timeout: 3))
        photos.tap()

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons["Allow Full Access"]
        if allow.waitForExistence(timeout: 2) {
            // First run on this simulator: iOS's own prompt is the choice.
            allow.tap()
        } else {
            // Already answered: exp. asks Off / Selected / Full instead of reusing the old answer.
            XCTAssertTrue(app.buttons["photoAccess.off"].waitForExistence(timeout: 3), "Access choice did not appear")
            XCTAssertTrue(app.buttons["photoAccess.selected"].exists)
            XCTAssertTrue(app.buttons["photoAccess.full"].exists)
            attach(app, "Onboarding – photo access choice")
            app.buttons["photoAccess.full"].tap()
            app.navigationBars["Photo access"].buttons["Done"].tap()
        }

        XCTAssertTrue(app.buttons["onboarding.home"].waitForExistence(timeout: 3), "Onboarding should ask where home is")
        let tip = app.staticTexts["Turn on location for Camera"]
        XCTAssertTrue(tip.waitForExistence(timeout: 3), "Camera location tip missing once Photos is on")
        attach(app, "Onboarding – sources with camera tip")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
