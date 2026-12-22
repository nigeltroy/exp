import XCTest

/// To-do's Past filter (followed by Search), the detail wording, general categories and the full-screen photo.
/// Seeds four experiences: a restaurant, a jewelry brand with no location, a concert 10 days ago and a market in 10 days.
final class ExperienceUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "YES", "-uitest.seedExperiences", "YES", "-filter.showPast", "NO"]
        app.launch()
        app.tabBars.buttons["To-do"].tap()
        XCTAssertTrue(app.staticTexts["Corduroy Lounge"].waitForExistence(timeout: 5))
    }

    func testPastEventsAreHiddenByDefaultOnEveryTab() throws {
        XCTAssertFalse(app.staticTexts["Harbourfront Jazz"].exists, "A concert from 10 days ago should be hidden by default")
        XCTAssertTrue(app.staticTexts["Winter Night Market"].exists, "An upcoming market should show")
        XCTAssertTrue(app.staticTexts["Emily Gao"].exists, "An undated brand is never past")
        snapshot("To-do – past hidden")

        // Search follows the same filter.
        app.tabBars.buttons["Search"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("Jazz")
        XCTAssertFalse(app.staticTexts["Harbourfront Jazz"].waitForExistence(timeout: 2), "Search shows a past event while Past is off")

        leaveSearch()
        app.buttons["todo.showPast"].tap()
        XCTAssertTrue(app.staticTexts["Harbourfront Jazz"].waitForExistence(timeout: 3), "Past shows the old concert")
        snapshot("To-do – past shown")

        app.tabBars.buttons["Search"].tap()
        let searchAgain = app.searchFields.firstMatch
        XCTAssertTrue(searchAgain.waitForExistence(timeout: 3))
        searchAgain.tap()
        if let typed = searchAgain.value as? String, typed.contains("Jazz") == false { searchAgain.typeText("Jazz") }
        XCTAssertTrue(app.staticTexts["Harbourfront Jazz"].waitForExistence(timeout: 3), "Search should follow To-do's Past filter")

        leaveSearch()
        app.buttons["todo.showPast"].tap()
    }

    private func leaveSearch() {
        let close = app.buttons["Close"]
        if close.exists { close.tap() }
        app.tabBars.buttons["To-do"].tap()
        XCTAssertTrue(app.buttons["todo.showPast"].waitForExistence(timeout: 3))
    }

    private func text(containing value: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", value, value)).firstMatch
    }

    func testDetailUsesGeneralCategoryAndExploredWording() throws {
        app.staticTexts["Emily Gao"].tap()
        XCTAssertTrue(text(containing: "Jewelry").waitForExistence(timeout: 3), "What it is should be the general category")
        XCTAssertFalse(text(containing: "Ring brand").exists)
        XCTAssertTrue(app.buttons["I've explored this"].exists, "No location: I've explored this")
        XCTAssertFalse(text(containing: "When").exists, "A brand has no event date, even if one was read from the screenshot")
        XCTAssertFalse(app.buttons.containing(NSPredicate(format: "label CONTAINS[c] 'tick off'")).firstMatch.exists)
        snapshot("Detail – no location")
        app.navigationBars.buttons.firstMatch.tap()

        app.staticTexts["Corduroy Lounge"].tap()
        XCTAssertTrue(text(containing: "Restaurant").waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["I've been here"].exists, "With a place: I've been here")
    }

    func testPhotoOpensFullScreen() throws {
        app.staticTexts["Corduroy Lounge"].tap()
        let photo = app.buttons["detail.photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 3))
        photo.tap()
        let close = app.buttons["photoViewer.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 3), "Full-screen photo did not open")
        snapshot("Photo – full screen")
        // Unzoomed, the photo fits the screen (a layout bug once drew it at several times the screen size).
        let shown = app.images["photoViewer.image"]
        XCTAssertTrue(shown.waitForExistence(timeout: 3))
        let screen = app.windows.firstMatch.frame
        XCTAssertLessThanOrEqual(shown.frame.width, screen.width + 1, "Photo is wider than the screen: \(shown.frame)")
        XCTAssertLessThanOrEqual(shown.frame.height, screen.height + 1, "Photo is taller than the screen: \(shown.frame)")
        let image = app.otherElements["Source photo"].firstMatch.exists ? app.otherElements["Source photo"].firstMatch : app.scrollViews.firstMatch
        image.doubleTap()
        snapshot("Photo – full screen zoomed")
        close.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 3), "Closing returns to the detail")
    }

    /// Two finds from one shared picture: each lists the other, and the viewer's panel opens it.
    func testOpeningAnotherExperienceFromThePhotoViewer() throws {
        app.staticTexts["Hollow Oak"].tap()
        let companion = app.buttons.matching(identifier: "detail.alsoInPhoto.row").matching(NSPredicate(format: "label CONTAINS 'Bread'")).firstMatch
        XCTAssertTrue(companion.waitForExistence(timeout: 3), "Also in this photo should list the other find")
        let photo = app.buttons["detail.photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 3))
        photo.tap()
        let row = app.buttons.matching(identifier: "photoViewer.panel.row").matching(NSPredicate(format: "label CONTAINS 'Bread'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3), "The panel should list both finds")
        snapshot("Photo – experiences in this photo")
        row.tap()
        XCTAssertTrue(app.buttons["photoViewer.close"].waitForNonExistence(timeout: 4), "The viewer should close")
        XCTAssertTrue(app.navigationBars["Bread & Butter"].waitForExistence(timeout: 4), "Picking it in the panel should open its detail")
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
