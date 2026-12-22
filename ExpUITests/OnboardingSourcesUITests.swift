import XCTest

/// Step 3 of onboarding: choosing photo access again once iOS has been answered, and the Camera location tip.
final class OnboardingSourcesUITests: XCTestCase {
    func testPhotosCardAsksForLevelAndShowsCameraLocationTip() throws {
        // First time: iOS's own prompt is the choice.
        let app = XCUIApplication()
        // Start from the default range: a retry would find the year that the first try picked and saved.
        app.launchArguments += ["-onboarding.completed", "NO", "-scan.range", "sixMonths"]
        resetPhotosAuthorization(app)
        app.launch()

        app.buttons["Get started"].tap()
        XCTAssertTrue(app.staticTexts["How exp. works"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Skip"].exists, "Onboarding has no Skip")
        app.buttons["Continue"].firstMatch.tap()
        app.buttons["Continue"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Where do your experiences come from?"].waitForExistence(timeout: 5))

        photosCard(app).tap()
        allowFullPhotoAccess()
        // Full access: "How far back?", six months picked.
        let sixMonths = app.buttons["lookback.sixMonths"]
        XCTAssertTrue(sixMonths.waitForExistence(timeout: 3), "How far back? should show with full access")
        XCTAssertTrue(sixMonths.isSelected, "6 months is the default")
        app.buttons["lookback.oneYear"].tap()
        XCTAssertTrue(app.buttons["lookback.oneYear"].isSelected)
        XCTAssertTrue(app.staticTexts["lookback.estimate"].exists)
        attach(app, "Onboarding – how far back")
        assertHomeAndCameraTip(app)
        attach(app, "Onboarding – sources with camera tip")
        app.terminate()

        // Once iOS has been answered: exp. asks Off / Selected / Full instead of reusing the old answer.
        let again = XCUIApplication()
        again.launchArguments += ["-onboarding.completed", "NO", "-uitest.onboardingStep", "3", "-sources.photos", "NO"]
        again.launch()
        XCTAssertTrue(again.staticTexts["Where do your experiences come from?"].waitForExistence(timeout: 5))
        photosCard(again).tap()
        XCTAssertTrue(again.buttons["photoAccess.off"].waitForExistence(timeout: 3), "Access choice did not appear")
        XCTAssertTrue(again.buttons["photoAccess.selected"].exists)
        XCTAssertTrue(again.buttons["photoAccess.full"].exists)
        attach(again, "Onboarding – photo access choice")
        again.buttons["photoAccess.full"].tap()
        again.navigationBars["Photo access"].buttons["Done"].tap()
        assertHomeAndCameraTip(again)
    }

    private func photosCard(_ app: XCUIApplication) -> XCUIElement {
        let photos = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Photos'")).firstMatch
        XCTAssertTrue(photos.waitForExistence(timeout: 3), "No Photos card")
        return photos
    }

    private func assertHomeAndCameraTip(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.buttons["onboarding.home"].waitForExistence(timeout: 3), "Onboarding should ask where home is",
                      file: file, line: line)
        XCTAssertTrue(app.staticTexts["Turn on location for Camera"].waitForExistence(timeout: 3),
                      "Camera location tip missing once Photos is on", file: file, line: line)
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
