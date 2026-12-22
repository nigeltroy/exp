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
        app.launchArguments += ["-onboarding.completed", "YES", "-uitest.notificationsGranted", "YES"]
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

    // MARK: Digest sub-rows

    /// Time and Day are sub-settings: their controls must be visibly smaller than a main row.
    func testDigestSubRowsAreCompact() throws {
        ensureToggleOn(app.switches["Morning digest"])
        ensureToggleOn(app.switches["Weekly digest"])

        let time = app.buttons["settings.morningTime"]
        let day = app.buttons["settings.weeklyDay"]
        for _ in 0..<3 { app.swipeDown() }
        scrollTo(app.staticTexts["Morning digest"])
        XCTAssertTrue(time.waitForExistence(timeout: 3), "Morning Time dropdown missing while the digest is on")
        scrollTo(day)
        XCTAssertTrue(day.exists, "Weekly Day dropdown missing while the digest is on")
        snapshot("Settings – digest sub-rows")

        let mainRow = app.staticTexts["Morning digest"].frame
        let timeLabel = app.staticTexts["Time"].frame
        // The whole sub-row opens the menu (design: like Access, Home and Accounts), so the tap target
        // spans the row and is a comfortable height, while staying shorter than a main row.
        for (name, row) in [("Time", time), ("Day", day)] {
            XCTAssertGreaterThan(row.frame.width, app.frame.width * 0.6, "\(name) row isn't the full-width tap target")
            XCTAssertGreaterThanOrEqual(row.frame.height, 30, "\(name) row is only \(row.frame.height) pt tall")
            XCTAssertLessThanOrEqual(row.frame.height, 50, "\(name) row is \(row.frame.height) pt tall")
        }
        XCTAssertLessThan(timeLabel.height, mainRow.height, "Sub-row label should be smaller than the row title")
        XCTAssertEqual(timeLabel.minX, mainRow.minX, accuracy: 2, "Sub-row should line up with the row title above it")

        // The rows below must not overlap the sub-row.
        let weeklyTitle = app.staticTexts["Weekly digest"].frame
        XCTAssertGreaterThan(weeklyTitle.minY, time.frame.maxY, "Weekly digest overlaps the Time sub-row")

        // The menu opens and changes the value.
        let target = (time.value as? String) == "9 AM" ? "10 AM" : "9 AM"
        time.tap()
        let option = app.buttons[target].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 3), "Time menu did not open")
        snapshot("Settings – time menu")
        option.tap()
        XCTAssertEqual(time.value as? String, target)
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

    private func ensureToggleOn(_ toggle: XCUIElement) {
        scrollTo(toggle)
        guard (toggle.value as? String) != "1" else { return }
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        // First time: allow notifications in the system alert.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // iOS 27 doesn't always expose the notification prompt as an Alert, so match its button directly.
        let allow = springboard.buttons.matching(NSPredicate(format: "label == %@", "Allow")).firstMatch
        if allow.waitForExistence(timeout: 5) {
            allow.tap()
            _ = allow.waitForNonExistence(timeout: 5)
        }
        let on = NSPredicate(format: "value == '1'")
        expectation(for: on, evaluatedWith: toggle)
        waitForExpectations(timeout: 10)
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
