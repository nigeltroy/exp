import XCTest

/// Settings › Notifications: everything off at first, options under what's on, and each thing iOS can refuse.
/// iOS's answers are stood in for by launch arguments, as its prompts can't be answered reliably in CI.
final class NotificationSettingsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws { continueAfterFailure = false }

    /// `-notifications.settings none` hides what an earlier test saved.
    private func open(notifications: String = "notificationsGranted", location: String = "always", calendar: String = "granted",
                      extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "YES", "-notifications.settings", "none",
                                "-sources.calendar", "NO", "-sources.googleCalendar", "NO",
                                "-uitest.\(notifications)", "YES", "-uitest.locationAccess", location, "-uitest.calendar", calendar] + extra
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        let row = app.buttons["settings.notifications"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        scrollTo(row)
        XCTAssertTrue(row.label.contains("Off"), "Everything starts off: \(row.label)")
        row.tap()
        XCTAssertTrue(app.navigationBars["Notifications"].waitForExistence(timeout: 5))
    }

    func testEverythingStartsOffAndOptionsShowWhileOn() throws {
        open()
        for title in ["Nearby nudges", "Morning digest", "Weekly digest"] {
            XCTAssertEqual(app.switches[title].value as? String, "0", "\(title) should start off")
        }
        XCTAssertFalse(app.buttons["notifications.nearby.distance"].exists)
        XCTAssertFalse(app.staticTexts["Digests include"].exists)
        snapshot("Notifications – all off")

        turnOn("Nearby nudges")
        for id in ["categories", "nearby.distance", "nearby.from", "nearby.until", "nearby.limit"] {
            XCTAssertTrue(app.buttons["notifications.\(id)"].waitForExistence(timeout: 3), "No \(id) row")
        }
        XCTAssertFalse(app.buttons["notifications.location"].exists, "With Always there's nothing to fix")
        turnOn("Morning digest")
        turnOn("Weekly digest")
        for _ in 0..<3 { app.swipeDown() }
        snapshot("Notifications – all on, top")
        let events = app.switches["Events you saved"]
        scrollTo(events)
        app.swipeUp()
        XCTAssertEqual(events.value as? String, "1")
        // No calendar is on under Sources. Turning this on turns on Apple Calendar.
        XCTAssertEqual(app.switches["Places near your calendar plans"].value as? String, "0")
        turnOn("Places near your calendar plans")
        XCTAssertTrue(app.buttons["notifications.plans.distance"].waitForExistence(timeout: 3))
        snapshot("Notifications – all on, bottom")

        app.navigationBars["Notifications"].buttons.firstMatch.tap()
        let row = app.buttons["settings.notifications"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("3 on"), row.label)
        snapshot("Settings – Notifications row")
        for _ in 0..<3 { app.swipeDown() }
        XCTAssertEqual(app.switches["Apple Calendar"].value as? String, "1")
    }

    func testMenusAndTimes() throws {
        open()
        turnOn("Morning digest")
        let days = app.buttons["notifications.morning.days"]
        XCTAssertGreaterThan(days.frame.width, app.frame.width * 0.6, "The whole row opens the menu")
        days.tap()
        XCTAssertTrue(app.buttons["Weekends"].firstMatch.waitForExistence(timeout: 3))
        snapshot("Notifications – days menu")
        app.buttons["Weekends"].firstMatch.tap()
        XCTAssertEqual(days.value as? String, "Weekends")

        let time = app.buttons["notifications.morning.time"]
        XCTAssertTrue((time.value as? String ?? "").hasPrefix("8:00"))
        time.tap()
        let hours = app.pickerWheels.firstMatch
        XCTAssertTrue(hours.waitForExistence(timeout: 3))
        hours.adjust(toPickerWheelValue: "7")
        snapshot("Notifications – time picker")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.93)).tap()
        XCTAssertTrue(hours.waitForNonExistence(timeout: 3))
        XCTAssertTrue((time.value as? String ?? "").hasPrefix("7:00"), "\(String(describing: time.value))")
    }

    func testCategories() throws {
        open()
        turnOn("Nearby nudges")
        let row = app.buttons["notifications.categories"]
        XCTAssertTrue(row.label.contains("All"), row.label)
        row.tap()
        let bar = app.buttons["notifications.category.bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["notifications.category.film"].exists, "Film & TV has no place")
        XCTAssertTrue(bar.isSelected)
        bar.tap()
        XCTAssertFalse(bar.isSelected)
        snapshot("Notifications – Categories")
        app.navigationBars["Categories"].buttons.firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("16 of 17"), row.label)

        row.tap()
        app.buttons["Select all"].tap()
        app.buttons["Clear all"].tap()
        app.navigationBars["Categories"].buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No categories are picked, so no nudges are sent."].waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("None"), row.label)
        snapshot("Notifications – no categories")
    }

    func testTurnedOffInIOS() throws {
        open(notifications: "notificationsDenied")
        XCTAssertTrue(app.staticTexts["Notifications are off in iOS"].exists)
        snapshot("Notifications – off in iOS")
        tap(app.switches["Morning digest"])
        XCTAssertTrue(app.alerts["Notifications are off"].waitForExistence(timeout: 3))
        app.alerts.buttons["Not now"].tap()
        XCTAssertEqual(app.switches["Morning digest"].value as? String, "0")
    }

    func testLocationWhileUsingApproximateAndOff() throws {
        open(location: "whileUsing")
        turnOn("Nearby nudges")
        let row = app.buttons["notifications.location"]
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        XCTAssertTrue(row.label.contains("While Using"), row.label)
        snapshot("Notifications – While Using")
        // Off again: iOS still allows location, so exp. offers the way to remove it.
        tap(app.switches["Nearby nudges"])
        XCTAssertTrue(app.alerts["Remove location access too?"].waitForExistence(timeout: 3))
        app.alerts.buttons["Keep access"].tap()
        app.terminate()

        open(location: "approximate")
        turnOn("Nearby nudges")
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        XCTAssertTrue(row.label.contains("Approximate"), row.label)
        snapshot("Notifications – approximate location")
        app.terminate()

        open(location: "denied")
        tap(app.switches["Nearby nudges"])
        XCTAssertTrue(app.alerts["Location is off"].waitForExistence(timeout: 3))
        app.alerts.buttons["Not now"].tap()
        XCTAssertEqual(app.switches["Nearby nudges"].value as? String, "0")
    }

    func testCalendarOff() throws {
        open(calendar: "denied")
        turnOn("Weekly digest")
        let plans = app.switches["Places near your calendar plans"]
        scrollTo(plans)
        tap(plans)
        XCTAssertTrue(app.alerts["Calendar access is off"].waitForExistence(timeout: 3))
        snapshot("Notifications – calendar off")
        app.alerts.buttons["Not now"].tap()
        XCTAssertEqual(plans.value as? String, "0")
    }

    // MARK: Helpers

    private func scrollTo(_ element: XCUIElement) {
        var tries = 0
        while !(element.exists && element.isHittable && element.frame.maxY < app.frame.height - 140) && tries < 12 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
            tries += 1
        }
    }

    private func tap(_ toggle: XCUIElement) {
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
    }

    /// A tap straight after scrolling can be dropped, so this tries again.
    private func turnOn(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = app.switches[title]
        scrollTo(toggle)
        let isOn = NSPredicate(format: "value == '1'")
        for _ in 0..<3 where (toggle.value as? String) != "1" {
            tap(toggle)
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: isOn, object: toggle)], timeout: 4)
        }
        XCTAssertEqual(toggle.value as? String, "1", "\(title) didn't turn on", file: file, line: line)
    }

    private func snapshot(_ name: String) {
        sleep(1)  // Rows animate in.
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
