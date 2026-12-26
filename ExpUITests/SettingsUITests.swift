import XCTest

/// Layout checks for the Settings tab. These run in the Simulator before every install,
/// and each test saves screenshots into the test results so a person can look at them too.
///
/// Run with `scripts/check.sh` (unit tests, UI tests, then screenshots exported to a folder).
final class SettingsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // Skip onboarding: values in the argument domain win over what the app saved.
        app.launchArguments += ["-onboarding.completed", "YES"]
        // Photos starts unanswered on every run, so the photo tests see the same thing on any simulator.
        resetPhotosAuthorization(app)
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    // MARK: Reset confirmation

    /// The reset confirmation must point at the Reset app button, not at another part of the list.
    func testResetConfirmationIsAnchoredToResetButton() throws {
        let reset = app.buttons["settings.resetApp"]
        scrollTo(reset)
        reset.tap()

        let confirm = app.buttons["Reset and start onboarding"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Reset confirmation did not appear")
        snapshot("Settings – reset confirmation")

        // On iOS 27 the confirmation is a popover that grows out of its anchor.
        // The bubble's nearest edge has to sit right next to the button.
        let bubble = confirmationBubble(containing: confirm)
        let gap = max(bubble.minY - reset.frame.maxY, reset.frame.minY - bubble.maxY, 0)
        XCTAssertLessThan(
            gap, 24,
            "Reset confirmation is \(Int(gap)) pt away from the Reset app button (bubble \(bubble), button \(reset.frame))"
        )

        // Leave without resetting.
        app.buttons["Cancel"].firstMatch.tapIfExists()
        if confirm.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap() }
    }

    // MARK: Photo access

    /// Turning Photos off offers to remove iOS access; turning it on again always asks Off / Selected / Full.
    func testPhotosAsksForAccessLevelEveryTime() throws {
        let toggle = app.switches["Photos"]
        scrollTo(toggle)
        XCTAssertEqual(toggle.value as? String, "0", "Photos is on before iOS has been asked")
        // First time: iOS's own prompt is the choice.
        toggle.tap()
        allowFullPhotoAccess()
        XCTAssertTrue(waitForValue("1", of: toggle), "Photos did not turn on after allowing access")
        XCTAssertTrue(app.buttons["settings.photoAccess"].exists, "Access sub-row missing while Photos is on")

        // Off: exp. stops, and offers to remove iOS access too.
        toggle.tap()
        let keep = app.buttons["Keep access"]
        XCTAssertTrue(keep.waitForExistence(timeout: 3), "No offer to remove iOS photo access")
        snapshot("Photos – remove access offer")
        keep.tap()
        XCTAssertEqual(toggle.value as? String, "0")

        // On again: asks for the level, not silently back to the old one.
        toggle.tap()
        XCTAssertTrue(app.buttons["photoAccess.off"].waitForExistence(timeout: 3), "Access choice did not appear")
        XCTAssertTrue(app.buttons["photoAccess.selected"].exists)
        XCTAssertTrue(app.buttons["photoAccess.full"].exists)
        snapshot("Photos – access choice")
        choose(.full)
        XCTAssertEqual(toggle.value as? String, "1")
    }

    private enum Level: String { case off, selected, full }

    private func choose(_ level: Level) {
        let option = app.buttons["photoAccess.\(level.rawValue)"]
        XCTAssertTrue(option.waitForExistence(timeout: 3), "Access choice did not appear")
        option.tap()
        app.navigationBars["Photo access"].buttons["Done"].tap()
    }

    private func waitForValue(_ value: String, of element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let predicate = NSPredicate(format: "value == %@", value)
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: element)],
                                timeout: timeout) == .completed
    }

    // MARK: Home location

    /// Home is set by searching for a city, shows under Photos, and can be removed.
    func testHomeLocationCanBeSetAndRemoved() throws {
        let toggle = app.switches["Photos"]
        scrollTo(toggle)
        toggle.tap()
        allowFullPhotoAccess()
        XCTAssertTrue(waitForValue("1", of: toggle), "Photos did not turn on after allowing access")
        let row = app.buttons["settings.homeLocation"]
        XCTAssertTrue(row.waitForExistence(timeout: 3), "Home row missing under Photos")
        row.tap()

        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("Toronto")
        let result = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Toronto'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10), "No city suggestions")
        snapshot("Home location – search")
        result.tap()

        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Toronto"), "Home row shows \(row.label)")
        snapshot("Settings – home set")

        row.tap()
        XCTAssertTrue(app.buttons["Remove home location"].waitForExistence(timeout: 3))
        app.buttons["Remove home location"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        XCTAssertTrue(row.label.contains("Not set"), "Home row shows \(row.label) after removing")
    }

    /// Whole-tab screenshots, top and bottom, for a person to look over.
    func testSettingsScreenshots() throws {
        snapshot("Settings – top")
        let reset = app.buttons["settings.resetApp"]
        scrollTo(reset)
        snapshot("Settings – bottom")
        XCTAssertTrue(app.staticTexts["FAQ"].exists, "FAQ row missing")
        XCTAssertFalse(app.staticTexts["Privacy"].exists, "Privacy row should be gone; privacy lives in the FAQ")
    }

    // MARK: Helpers

    private func scrollTo(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        var tries = 0
        // Short drags, so the rows around the element stay on screen too.
        while !(element.exists && element.isHittable && element.frame.maxY < app.frame.height - 140) && tries < 15 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
            tries += 1
        }
        XCTAssertTrue(element.isHittable, "Could not scroll to \(element)", file: file, line: line)
    }

    /// The frame of the popover or sheet that holds a confirmation button.
    private func confirmationBubble(containing button: XCUIElement) -> CGRect {
        for query in [app.popovers, app.sheets, app.alerts] where query.count > 0 {
            let frame = query.firstMatch.frame
            if frame.contains(CGPoint(x: button.frame.midX, y: button.frame.midY)) { return frame }
        }
        // Fall back to the union of the dialog's own buttons and title.
        var frame = button.frame
        for label in ["Reset exp.?"] where app.staticTexts[label].exists {
            frame = frame.union(app.staticTexts[label].frame)
        }
        return frame
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

private extension XCUIElement {
    func tapIfExists() { if exists && isHittable { tap() } }
}
