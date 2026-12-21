import XCTest

/// On "Selected photos" (iOS Limited access) exp. never asks for more photos on its own.
/// The limited-library picker opens only from the explicit "Change selected photos" row, and
/// "You're set" has no selected-photos card.
///
/// The Simulator can't be put on Limited access, so `-uitest.photoAccess limited` makes exp. behave
/// as if it were, and the picker is replaced by an alert titled "uitest.limitedPicker".
final class LimitedPhotoAccessUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    func testSelectedPhotosRowDoesNotOpenPicker() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "YES", "-uitest.notificationsGranted", "YES",
                                "-uitest.photoAccess", "limited", "-sources.photos", "YES"]
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))

        let access = app.buttons["settings.photoAccess"]
        XCTAssertTrue(access.waitForExistence(timeout: 5), "Access sub-row missing on Selected photos")
        access.tap()
        let selected = app.buttons["photoAccess.selected"]
        XCTAssertTrue(selected.waitForExistence(timeout: 3), "Photo access sheet did not open")

        let change = app.buttons["photoAccess.changeSelection"]
        XCTAssertTrue(change.exists, "No Change selected photos row while on Selected photos")
        sleep(1)
        snapshot("Photo access – selected photos")

        // Tapping the selected level itself must not bring up the picker.
        selected.tap()
        let picker = app.alerts["uitest.limitedPicker"]
        XCTAssertFalse(picker.waitForExistence(timeout: 2), "Tapping Selected photos opened the photo picker")
        XCTAssertTrue(app.navigationBars["Photo access"].exists)

        // The row sits right under Selected photos, above Full access.
        let full = app.buttons["photoAccess.full"]
        XCTAssertGreaterThanOrEqual(change.frame.minY, selected.frame.maxY - 1)
        XCTAssertLessThanOrEqual(change.frame.maxY, full.frame.minY + 1)
        // 44 pt in the layout; the iOS 27 sheet draws its contents at about 0.96 scale, so allow 42.
        XCTAssertGreaterThanOrEqual(change.frame.height, 42, "Change selected photos is under 44 pt tall")

        // The explicit row does open it.
        change.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 3), "Change selected photos did not open the picker")
        picker.buttons["Close"].tap()

        // Choosing another level hides the row.
        app.buttons["photoAccess.full"].tap()
        XCTAssertTrue(change.waitForNonExistence(timeout: 2), "Change selected photos shown while Full access is chosen")
    }

    func testYoureSetHasNoSelectedPhotosCard() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "NO", "-uitest.onboardingStep", "6",
                                "-uitest.photoAccess", "limited"]
        app.launch()
        XCTAssertTrue(app.buttons["Go to my map"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("You're set – selected photos")

        let reading = NSPredicate(format: "label CONTAINS 'Reading the'")
        XCTAssertEqual(app.staticTexts.matching(reading).count, 0, "You're set still shows the selected-photos card")
        let newOnes = NSPredicate(format: "label CONTAINS 'New ones only come in'")
        XCTAssertEqual(app.staticTexts.matching(newOnes).count, 0, "You're set still shows the selected-photos lede")
        let lede = NSPredicate(format: "label BEGINSWITH 'Your experiences will pop up on the map'")
        XCTAssertEqual(app.staticTexts.matching(lede).count, 1, "You're set lede is not the full-access text")
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
