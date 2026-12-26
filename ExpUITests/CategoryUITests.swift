import XCTest

/// Film & TV has no place, and the new categories on the Map, To-do and Search. Seeds a stay, a bakery, a jeweller,
/// a museum and a film that has coordinates stored.
final class CategoryUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "YES", "-uitest.seedCategories", "YES", "-filter.showPast", "NO"]
        app.launch()
    }

    func testAFilmHasNoPinPlaceOrDirections() throws {
        let stay = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Fernhill Cabins'")).firstMatch
        XCTAssertTrue(stay.waitForExistence(timeout: 15), "The stay should be on the map")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'The Last Lighthouse'")).firstMatch.exists,
                       "A film has no pin, even with coordinates")
        sleep(2)  // The map draws its streets.
        snapshot("Categories – Map")

        app.tabBars.buttons["To-do"].tap()
        let film = app.staticTexts["The Last Lighthouse"]
        XCTAssertTrue(film.waitForExistence(timeout: 5))
        snapshot("Categories – To-do")

        film.tap()
        XCTAssertTrue(app.buttons["I’ve watched this"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Get directions"].exists)
        XCTAssertFalse(app.staticTexts["Where"].exists)
        snapshot("Categories – film detail")

        let report = app.buttons["detail.report"]
        for _ in 0..<4 where !report.isHittable { app.swipeUp() }
        report.tap()
        let notAFilm = app.buttons["report.reason.notPlace"]
        XCTAssertTrue(notAFilm.waitForExistence(timeout: 5))
        XCTAssertTrue(notAFilm.label.contains("Not a film or show"))
        XCTAssertFalse(app.buttons["report.reason.place"].exists)
        XCTAssertFalse(app.buttons["report.reason.date"].exists)
        sleep(1)
        snapshot("Categories – film report")
    }

    func testSearchFindsCultureByItsOldName() throws {
        app.tabBars.buttons["Search"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("museum")
        XCTAssertTrue(app.staticTexts["Halden House"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Fernhill Cabins"].exists)
        snapshot("Categories – Search")
    }

    func testAFilmSharedAgainIsAlreadyInTodo() throws {
        app.terminate()
        app.launchArguments += ["-uitest.sharedAgain", "YES", "-uitest.toastSeconds", "60"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Already in To-do"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["It was already in To-do."].exists)
        sleep(2)
        snapshot("Categories – already in To-do")
        app.buttons["View"].tap()  // The card around it shares the identifier.
        XCTAssertTrue(app.navigationBars["The Last Lighthouse"].waitForExistence(timeout: 5), "View opens the film")
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
