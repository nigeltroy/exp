import XCTest

/// The two onboarding screens: one iOS prompt (Photos), then the Map whatever the answer.
final class OnboardingUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testTwoScreensOnePromptThenTheMap() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "NO", "-notifications.settings", "none"]
        resetPhotosAuthorization(app)
        app.launch()
        assertButtonOnScreen(app, "Get started")
        attach(app, "Onboarding – Welcome")
        app.buttons["Get started"].tap()

        assertButtonOnScreen(app, "Continue")
        for title in ["Start with your photos"] { XCTAssertTrue(app.staticTexts[title].exists) }
        for fact in ["Stays on your iPhone", "Starts with the last 6 months", "Notifications are off"] {
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", fact)).firstMatch
            XCTAssertTrue(row.exists, "No \(fact)")
        }
        XCTAssertFalse(app.buttons["Back"].exists)
        XCTAssertFalse(app.buttons["Not now"].exists)
        attach(app, "Onboarding – Start with your photos")

        app.buttons["Continue"].tap()
        allowFullPhotoAccess()
        XCTAssertTrue(app.tabBars.buttons["Map"].waitForExistence(timeout: 10), "Continue should end on the Map")
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.waitForExistence(timeout: 3),
                       "Only Photos is asked for")
        app.tabBars.buttons["Settings"].tap()
        let row = app.buttons["settings.notifications"]
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.label.contains("Off"), "Notifications should be off: \(row.label)")
        app.terminate()

        // Photos answered before, as after Reset app: no prompt, straight to the Map.
        let again = XCUIApplication()
        again.launchArguments += ["-onboarding.completed", "NO", "-sources.photos", "NO"]
        again.launch()
        again.buttons["Get started"].tap()
        again.buttons["Continue"].tap()
        XCTAssertTrue(again.tabBars.buttons["Map"].waitForExistence(timeout: 10))
    }

    func testWithoutPhotoAccessItStillEndsOnTheMap() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "NO", "-uitest.photoAccess", "none"]
        app.launch()
        app.buttons["Get started"].tap()
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.tabBars.buttons["Map"].waitForExistence(timeout: 10))
    }

    /// The text scrolls and the button stays on screen.
    func testLargestText() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "NO", "-uitest.photoAccess", "none",
                                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        assertButtonOnScreen(app, "Get started")
        attach(app, "Onboarding – largest text, Welcome")
        app.buttons["Get started"].tap()
        assertButtonOnScreen(app, "Continue")
        attach(app, "Onboarding – largest text")
        app.swipeUp()
        app.swipeUp()
        app.swipeUp()
        let last = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Notifications are off'")).firstMatch
        XCTAssertLessThanOrEqual(last.frame.maxY, app.buttons["Continue"].frame.minY + 1, "The last row can't be scrolled clear of the button")
        attach(app, "Onboarding – largest text, scrolled")
    }

    private func assertButtonOnScreen(_ app: XCUIApplication, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "No \(label)", file: file, line: line)
        sleep(1)  // The screen fades in.
        let screen = app.windows.firstMatch.frame
        // 34 pt home-indicator inset on Face ID iPhones; the button must end above it.
        XCTAssertLessThanOrEqual(button.frame.maxY, screen.maxY - 34, "\(label) runs under the home indicator", file: file, line: line)
        XCTAssertGreaterThan(button.frame.height, 40, "\(label) is squashed", file: file, line: line)
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
