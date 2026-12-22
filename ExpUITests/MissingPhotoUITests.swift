import XCTest

/// An experience whose source photo was deleted from the library keeps a placeholder. Needs real full access
/// (only then can exp. tell a photo is gone), granted through onboarding's Photos card. Screens for the PR.
final class MissingPhotoUITests: XCTestCase {
    func testDeletedSourcePhotoShowsThePlaceholder() throws {
        let setup = XCUIApplication()
        setup.launchArguments += ["-onboarding.completed", "NO", "-uitest.onboardingStep", "3", "-sources.photos", "NO"]
        resetPhotosAuthorization(setup)
        setup.launch()
        let photos = setup.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Photos'")).firstMatch
        XCTAssertTrue(photos.waitForExistence(timeout: 5), "No Photos card")
        photos.tap()
        allowFullPhotoAccess()
        setup.terminate()

        // Photos stays off in exp., so nothing is scanned; access is all the placeholder needs.
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "YES", "-sources.photos", "NO",
                                "-uitest.seedExperiences", "YES", "-uitest.seedMissingPhoto", "YES", "-filter.showPast", "NO"]
        app.launch()
        app.tabBars.buttons["To-do"].tap()
        let row = app.staticTexts["Paper Lantern"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        attach(app, "To-do – photo no longer in the library")
        row.tap()
        XCTAssertTrue(app.navigationBars["Paper Lantern"].waitForExistence(timeout: 3))
        attach(app, "Detail – photo no longer in the library")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
