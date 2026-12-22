import XCTest

/// Couldn’t read with seeded failures (two photos, a shared photo and a shared link): the Map card, the sheet it
/// opens, the Settings list, and the empty state once everything is skipped or deleted. Screens for the PR.
final class FailedItemsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "YES", "-uitest.seedExperiences", "YES", "-uitest.seedFailed", "YES",
                                "-scan.failedNotice.photos", "0", "-scan.failedNotice.shares", "0"]
        // Without full access nothing can tell the seeded photos aren't in the library, so they stay listed.
        resetPhotosAuthorization(app)
        app.launch()
    }

    func testCouldntReadScreens() throws {
        app.tabBars.buttons["Map"].tap()
        let review = app.buttons["map.failed.review"]
        XCTAssertTrue(review.waitForExistence(timeout: 8), "The Map should say some items couldn't be read")
        attach("Map – couldn't be read card")
        review.tap()
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 3))
        attach("Couldn't read – sheet from the Map")
        done.tap()

        app.tabBars.buttons["Settings"].tap()
        let row = app.buttons["settings.failed"]
        for _ in 0..<5 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.exists, "Settings lists Couldn't read")
        attach("Settings – Couldn't read row")
        row.tap()
        XCTAssertTrue(app.buttons["failed.retryAll"].waitForExistence(timeout: 3))
        let photoRow = app.cells.containing(.button, identifier: "failed.retry").firstMatch
        XCTAssertEqual(photoRow.frame.height, 72, accuracy: 1.5, "Couldn't read rows are 72 pt, as on the board")
        attach("Couldn't read – photos and shared items")

        // Skip both photos, delete both shared items: the empty state.
        for _ in 0..<2 {
            let cell = app.cells.containing(.button, identifier: "failed.retry").firstMatch
            guard cell.waitForExistence(timeout: 3) else { break }
            cell.swipeLeft()
            app.buttons["Skip"].firstMatch.tap()
        }
        for index in 0..<2 {
            let cell = app.cells.containing(.button, identifier: "failed.share.retry").firstMatch
            XCTAssertTrue(cell.waitForExistence(timeout: 3), "Both seeded shared items are listed")
            guard cell.exists else { break }
            cell.swipeLeft()
            app.buttons["Delete"].firstMatch.tap()
            // The confirmation's own Delete button is the last one on screen.
            let message = app.staticTexts["exp. may have the only copy. It’s removed for good."]
            XCTAssertTrue(message.waitForExistence(timeout: 3), "Deleting a shared item asks first")
            if index == 0 { attach("Couldn't read – delete a shared item") }
            app.buttons.matching(NSPredicate(format: "label == 'Delete'")).allElementsBoundByIndex.last?.tap()
        }
        XCTAssertTrue(app.staticTexts["Nothing left to retry"].waitForExistence(timeout: 5), "Empty once everything is handled")
        attach("Couldn't read – empty")
    }

    /// The scan card mid-scan, with the time left.
    func testScanCardWithTimeLeft() throws {
        app.terminate()
        app.launchArguments += ["-uitest.scanCard", "scanning"]
        app.launch()
        app.tabBars.buttons["Map"].tap()
        XCTAssertTrue(app.staticTexts["Looking through your photos"].waitForExistence(timeout: 8))
        attach("Map – scanning with time left")
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
