import XCTest

/// Questions in Search. A script stands in for Apple's model, which simulators may not have; finding, wording and
/// screens are the real ones. Places are made up, all due north of the spot the app is told it's at.
final class AskUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(_ arguments: String..., ask: String = "available", seed: String = "near", here: Bool = true, opensSearch: Bool = true) {
        app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "YES", "-filter.showPast", "NO", "-uitest.seedAsk", seed, "-uitest.ask", ask,
                                "-AppleLocale", "en_CA"]
        if here { app.launchArguments += ["-uitest.here", "43.66,-79.36"] }
        app.launchArguments += arguments
        app.launch()
        guard opensSearch else { return }
        app.tabBars.buttons["Search"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
    }

    private var field: XCUIElement { app.searchFields.firstMatch }
    private var askRow: XCUIElement { app.buttons["search.ask"] }
    private var rows: XCUIElementQuery { app.buttons.matching(identifier: "ask.row") }

    private func type(_ text: String) {
        field.tap()
        field.typeText(text)
    }

    /// The newest answer that starts like this, whatever kind of space it uses.
    private func waitForAnswer(_ start: String, timeout: TimeInterval = 8, line: UInt = #line) {
        let answer = app.staticTexts.matching(NSPredicate(format: "identifier == 'ask.answer' AND label BEGINSWITH %@", start)).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: timeout), "No answer starting “\(start)”", line: line)
    }

    /// A new question goes to the top, just under the field, whatever was asked before it.
    private func assertAtTop(_ question: String, line: UInt = #line) {
        sleep(1)  // The scroll settles.
        let bubble = app.staticTexts["You asked: \(question)"]
        XCTAssertTrue(bubble.exists, "“\(question)” isn't on the screen", line: line)
        let gap = bubble.frame.minY - field.frame.maxY
        XCTAssertTrue((0..<50).contains(gap), "“\(question)” is \(gap) pt under the field, not at the top", line: line)
    }

    func testIdleSuggestionsAndTyping() throws {
        launch()
        XCTAssertTrue(app.staticTexts["Search or ask"].waitForExistence(timeout: 5) || app.otherElements.matching(NSPredicate(format: "label CONTAINS 'Search or ask'")).firstMatch.exists)
        XCTAssertEqual(app.buttons.matching(identifier: "ask.suggestion").count, 3)
        snapshot("Ask – idle")

        type("kiln")
        XCTAssertTrue(app.staticTexts["Kiln Coffee"].waitForExistence(timeout: 5))
        XCTAssertTrue(askRow.exists)
        XCTAssertGreaterThan(askRow.frame.minY, app.staticTexts["Kiln Coffee"].frame.minY, "The Ask row comes after the matches")
        snapshot("Ask – typing with a match")
        field.typeText("\n")
        XCTAssertFalse(app.buttons["ask.close"].waitForExistence(timeout: 2), "With matches, Return only closes the keyboard")
        XCTAssertTrue(app.staticTexts["Kiln Coffee"].exists)
    }

    func testAnswerFollowUpAndShowAll() throws {
        launch("-uitest.askSeconds", "2")
        type("Any saved restaurants around here?")
        XCTAssertTrue(askRow.waitForExistence(timeout: 5))
        snapshot("Ask – typing a question")
        field.typeText("\n")
        XCTAssertTrue(app.descendants(matching: .any)["ask.thinking"].waitForExistence(timeout: 4))
        snapshot("Ask – thinking")
        waitForAnswer("2 saved restaurants within")
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(app.buttons["ask.close"].isHittable)
        snapshot("Ask – answer")

        type("What about cafés?\n")
        waitForAnswer("1 saved café within")
        assertAtTop("What about cafés?")
        snapshot("Ask – follow-up")

        type("Show me all my restaurants\n")
        waitForAnswer("You’ve saved 8 restaurants")
        assertAtTop("Show me all my restaurants")
        snapshot("Ask – more than five")
        let showAll = app.buttons["ask.showAll"]
        for _ in 0..<3 where !showAll.isHittable { app.swipeUp() }
        XCTAssertEqual(showAll.label, "Show all 8")
        showAll.tap()
        XCTAssertTrue(app.staticTexts["Old Mill Diner"].waitForExistence(timeout: 3), "The done one is last")

        // After the longest answer, scrolled away from its question.
        type("Any saved cafés?\n")
        waitForAnswer("You’ve saved 1 café")
        assertAtTop("Any saved cafés?")

        // The chat outlives a visit to another tab, and Close ends it.
        app.buttons["ask.close"].tap()
        XCTAssertTrue(app.buttons["ask.suggestion"].firstMatch.waitForExistence(timeout: 5), "Closing returns to Search")
    }

    func testNoneNearbyAndWhatItCantAnswer() throws {
        launch(seed: "far")
        type("Any saved restaurants around here?\n")
        waitForAnswer("No saved restaurants within")
        XCTAssertEqual(rows.count, 3)
        snapshot("Ask – none nearby")
        type("Do I have any sushi places saved?\n")
        waitForAnswer("You haven’t saved any sushi places.")
        assertAtTop("Do I have any sushi places saved?")
        snapshot("Ask – none saved")
        type("What’s the weather tomorrow?\n")
        waitForAnswer("exp. can only answer")
        assertAtTop("What’s the weather tomorrow?")
        snapshot("Ask – can’t help")
        type("Crash test\n")
        waitForAnswer("Couldn’t answer that.")
        assertAtTop("Crash test")
        snapshot("Ask – couldn’t answer")
    }

    func testLocationNotAskedOffAndNoFix() throws {
        launch("-uitest.location", "off")
        type("Any saved restaurants around here?\n")
        waitForAnswer("Location is off")
        XCTAssertEqual(app.buttons["ask.action"].label, "Open iOS Settings")
        snapshot("Ask – location off")
        type("restaurants in Northgate\n")
        waitForAnswer("You’ve saved 2 restaurants in Northgate.")
        app.terminate()

        launch("-uitest.location", "noFix")
        type("Any saved restaurants around here?\n")
        waitForAnswer("Couldn’t get your location.", timeout: 15)
        snapshot("Ask – no fix")
        app.terminate()

        launch("-uitest.location", "ask")
        type("Any saved restaurants around here?\n")
        waitForAnswer("To find what’s around you")
        snapshot("Ask – location not asked")
        app.buttons["ask.action"].tap()
        waitForAnswer("2 saved restaurants within")
    }

    func testWithoutAppleIntelligenceSearchIsAsBefore() throws {
        for (state, note) in [("off", "To ask questions here, turn on"), ("downloading", "You can ask questions here once")] {
            launch(ask: state)
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", note)).firstMatch.waitForExistence(timeout: 5))
            snapshot("Ask – Apple Intelligence \(state)")
            app.terminate()
        }
        launch(ask: "unavailable")
        XCTAssertFalse(app.buttons["ask.suggestion"].exists)
        type("Any saved restaurants around here?")
        XCTAssertFalse(askRow.waitForExistence(timeout: 2))
        snapshot("Ask – typing without Apple Intelligence")
        field.typeText("\n")
        XCTAssertFalse(app.buttons["ask.close"].waitForExistence(timeout: 2))
    }

    func testADeletedExperienceLeavesTheAnswer() throws {
        launch()
        type("Any saved restaurants around here?\n")
        waitForAnswer("2 saved restaurants within")
        rows.element(boundBy: 0).tap()
        let delete = app.buttons["Delete experience"].firstMatch
        XCTAssertTrue(app.navigationBars["Saltwick Kitchen"].waitForExistence(timeout: 5))
        for _ in 0..<5 where !(delete.exists && delete.isHittable) { app.swipeUp() }
        delete.tap()
        XCTAssertTrue(app.navigationBars["Ask exp."].waitForExistence(timeout: 5), "Back in the chat")
        XCTAssertEqual(rows.count, 1, "The deleted one left the card")
    }

    /// What a tap in Siri's list opens. The app starts on Map.
    func testOpenedFromSiri() throws {
        launch("-uitest.siri", "Show me all my restaurants", "-uitest.siriTap", "all", opensSearch: false)
        waitForAnswer("You’ve saved 8 restaurants")
        XCTAssertTrue(app.buttons["ask.close"].isHittable)
        app.terminate()

        launch("-uitest.siri", "Show me all my restaurants", "-uitest.siriTap", "row", opensSearch: false)
        XCTAssertTrue(app.navigationBars["Saltwick Kitchen"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Back leads to Search")
        app.terminate()

        launch("-uitest.siri", "kiln", ask: "unavailable", opensSearch: false)
        XCTAssertTrue(app.staticTexts["Kiln Coffee"].waitForExistence(timeout: 10), "Without the model it's a word search")
        XCTAssertFalse(app.buttons["ask.close"].exists)
    }

    func testLargeText() throws {
        launch("-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL")
        snapshot("Ask – large text idle")
        type("Any saved restaurants around here?\n")
        waitForAnswer("2 saved restaurants within")
        snapshot("Ask – large text")
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
