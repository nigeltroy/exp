import XCTest

/// Settings › How far back, with full photo access: the list and the confirmation alert. Screens for the PR.
final class LookbackUITests: XCTestCase {
    func testHowFarBackListAndConfirmation() throws {
        // Real full access, so the photo counts load: grant it from onboarding's Photos card.
        let setup = XCUIApplication()
        setup.launchArguments += ["-onboarding.completed", "NO", "-uitest.onboardingStep", "3", "-sources.photos", "NO"]
        resetPhotosAuthorization(setup)
        setup.launch()
        let photos = setup.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Photos'")).firstMatch
        XCTAssertTrue(photos.waitForExistence(timeout: 5), "No Photos card")
        photos.tap()
        allowFullPhotoAccess()
        XCTAssertTrue(setup.buttons["lookback.sixMonths"].waitForExistence(timeout: 3))
        setup.terminate()

        let app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "YES", "-sources.photos", "YES"]
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        let row = app.buttons["settings.lookback"]
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 3), "How far back shows with full access")
        attach(app, "Settings – How far back row")
        row.tap()

        let all = app.buttons["lookback.row.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 3))
        // Rows wait for their counts.
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: all)
        XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 10), .completed, "All photos should be enabled once counted")
        XCTAssertEqual(all.frame.height, 60, accuracy: 1.5, "How far back rows are 60 pt, as on the board")
        attach(app, "How far back – list")
        all.tap()
        let cancel = app.alerts.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 3), "Going back asks first")
        attach(app, "How far back – confirm")
        cancel.tap()
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
