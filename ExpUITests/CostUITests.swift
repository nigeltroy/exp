import XCTest

/// Cost and rescan screens with seeded usage and placeholder keys (never real ones): Read photos with and its
/// prices, the switch sheet, Usage, the Rescan dialog, and the Map's paused and key cards. Screens for the PR.
final class CostUITests: XCTestCase {
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "YES", "-uitest.seedExperiences", "YES", "-uitest.seedUsage", "YES",
                                "-ai.provider", "claude",
                                // Photos off: on a simulator that already has full access, a scan would send them
                                // to Anthropic with the placeholder key.
                                "-sources.photos", "NO"] + extra
        app.launch()
        return app
    }

    func testProviderUsageAndRescanScreens() throws {
        let app = launch()
        app.tabBars.buttons["Settings"].tap()
        let readWith = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Read photos with'")).firstMatch
        for _ in 0..<4 where !readWith.isHittable { app.swipeUp() }
        attach(app, "Settings – reading photos")
        readWith.tap()
        XCTAssertTrue(app.buttons["provider.gemini"].waitForExistence(timeout: 3))
        attach(app, "Read photos with – prices")
        app.buttons["provider.gemini"].tap()
        let confirm = app.buttons["switch.confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Switching to a paid provider asks first")
        attach(app, "Switch to Gemini")
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 3))
        app.navigationBars.buttons.firstMatch.tap()

        let usageRow = app.buttons["settings.usage"]
        for _ in 0..<4 where !usageRow.isHittable { app.swipeUp() }
        XCTAssertTrue(usageRow.exists, "Usage shows once a paid provider has read photos")
        usageRow.tap()
        XCTAssertTrue(app.buttons["usage.limit"].waitForExistence(timeout: 3))
        attach(app, "Usage")
        app.navigationBars.buttons.firstMatch.tap()

        let rescan = app.buttons["settings.rescan"]
        for _ in 0..<4 where !rescan.isHittable { app.swipeUp() }
        rescan.tap()
        // iOS shows the dialog as a menu by the row, with no Cancel button: tapping outside dismisses it.
        let all = app.buttons["All photos"]
        XCTAssertTrue(all.waitForExistence(timeout: 5), "Rescan asks which photos")
        XCTAssertTrue(app.buttons["Photos with nothing found"].exists, "Rescan offers photos with nothing found")
        let estimate = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'All photos: '")).firstMatch
        XCTAssertTrue(estimate.exists, "The dialog shows each choice's estimate")
        attach(app, "Rescan photos – dialog")
        let dismiss = app.otherElements["PopoverDismissRegion"]
        // Tap beside the popover, never on it (its middle can be the menu itself).
        let outside = CGVector(dx: 0.05, dy: 0.5)
        (dismiss.exists ? dismiss : app).coordinate(withNormalizedOffset: outside).tap()
        XCTAssertTrue(all.waitForNonExistence(timeout: 3), "Tapping outside closes it without rescanning")
    }

    func testMapPausedAtTheLimit() throws {
        let app = launch(["-uitest.mapCard", "paused"])
        app.tabBars.buttons["Map"].tap()
        XCTAssertTrue(app.buttons["map.paused.limit"].waitForExistence(timeout: 8), "The Map shows the paused card")
        let waiting = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH '1 shared item is left'")).firstMatch
        XCTAssertTrue(waiting.exists, "The seeded shared link is the one item waiting")
        attach(app, "Map – paused at the limit")
    }

    func testMapKeyRejected() throws {
        let app = launch(["-uitest.mapCard", "keyRejected"])
        app.tabBars.buttons["Map"].tap()
        XCTAssertTrue(app.buttons["map.key.check"].waitForExistence(timeout: 8), "The Map shows the key card")
        attach(app, "Map – key turned down")
    }

    func testMapRescanning() throws {
        let app = launch(["-uitest.scanCard", "rescanning"])
        app.tabBars.buttons["Map"].tap()
        XCTAssertTrue(app.staticTexts["Rescanning your photos"].waitForExistence(timeout: 8))
        attach(app, "Map – rescanning, with the cost so far")
    }

    /// Over the limit: the longest Rescan message. With $1.22 of $5 spent, 100 photos (about $1) fit and 1,240
    /// (about $12) don't, so only All photos gets the warning line; with 420 and 1,240 both are over.
    func testRescanEstimatesOverTheLimit() throws {
        for (counts, warningText, name) in [("100,1240", "This costs more than", "Rescan photos – one choice over the limit"),
                                            ("420,1240", "Both cost more than", "Rescan photos – both over the limit")] {
            let app = launch(["-uitest.rescanCounts", counts])
            app.tabBars.buttons["Settings"].tap()
            let rescan = app.buttons["settings.rescan"]
            for _ in 0..<4 where !rescan.isHittable { app.swipeUp() }
            rescan.tap()
            XCTAssertTrue(app.buttons["All photos"].waitForExistence(timeout: 5), "Rescan asks which photos")
            let warning = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", warningText)).firstMatch
            XCTAssertTrue(warning.exists, "The message says the rescan costs more than what's left")
            let estimate = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'All photos: 1,240 photos'")).firstMatch
            XCTAssertTrue(estimate.exists, "The message lists each choice's estimate")
            attach(app, name)
            app.terminate()
        }
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
