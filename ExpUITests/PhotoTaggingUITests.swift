import XCTest

/// Photo tagging with the simulator's own photos, seeded in every stage (`-uitest.seedTagging`). Needs real full
/// access, granted through onboarding's Photos card. Screens for the PR.
final class PhotoTaggingUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(tagging: Bool = true, arguments: [String] = []) -> XCUIApplication {
        let setup = XCUIApplication()
        setup.launchArguments += ["-onboarding.completed", "NO", "-uitest.onboardingStep", "3", "-sources.photos", "NO"]
        resetPhotosAuthorization(setup)
        setup.launch()
        let photos = setup.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Photos'")).firstMatch
        XCTAssertTrue(photos.waitForExistence(timeout: 5), "No Photos card")
        photos.tap()
        allowFullPhotoAccess()
        setup.terminate()

        // Photos stays off in exp., so nothing is scanned.
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "YES", "-sources.photos", "NO",
                                "-uitest.seedExperiences", "YES", "-uitest.seedTagging", "YES", "-uitest.toastSeconds", "60",
                                "-developer.photoTagging", tagging ? "YES" : "NO"] + arguments
        app.launch()
        return app
    }

    private func openTagPhotos(_ app: XCUIApplication) {
        app.tabBars.buttons["Settings"].tap()
        let row = app.buttons["settings.tagPhotos"]
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        attach(app, "Settings – photo tagging on")
        row.tap()
        XCTAssertTrue(app.navigationBars["Tag photos"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tagPhotos.photo"].firstMatch.waitForExistence(timeout: 10), "The simulator has photos")
    }

    func testTaggingOnePhoto() throws {
        let app = launch()
        openTagPhotos(app)
        sleep(1)  // Thumbnails.
        attach(app, "Tag photos – all")

        // The first seeded photo has two experiences.
        app.buttons["tagPhotos.photo"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["tagging.stage"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["tagging.stage"].label, "Read, and 2 found")
        attach(app, "One photo – found")
        app.buttons["tagging.keep"].tap()
        XCTAssertTrue(app.buttons["tagging.keep"].isSelected)
        XCTAssertTrue(app.buttons["tagging.clear"].waitForExistence(timeout: 3), "Clear shows once something is tagged")

        let category = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Category of Kiln Coffee'")).firstMatch
        scrollClear(category, in: app)
        category.tap()
        let cafe = app.buttons["Café"].firstMatch
        XCTAssertTrue(cafe.waitForExistence(timeout: 5), "The category menu opens")
        attach(app, "One photo – category menu")
        cafe.tap()
        XCTAssertTrue(app.staticTexts["exp. said Shop"].waitForExistence(timeout: 3))
        attach(app, "One photo – new category")

        let addMissed = app.buttons["tagging.addMissed"]
        scrollClear(addMissed, in: app)
        addMissed.tap()
        let name = app.textFields["tagging.missedName"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.typeText("Marrow Kitchen")
        sleep(1)  // The list scrolls the row clear of the keyboard.
        XCTAssertLessThanOrEqual(name.frame.maxY, app.keyboards.firstMatch.frame.minY, "The keyboard covers the row")
        attach(app, "One photo – add one exp. missed")
        name.typeText("\n")
        XCTAssertTrue(app.staticTexts["Added by you"].waitForExistence(timeout: 3))

        let addTag = app.buttons["tagging.addTag"]
        scrollClear(addTag, in: app)
        addTag.tap()
        let field = app.textFields["tagging.newTag"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        sleep(1)  // The list scrolls the field clear of the keyboard.
        let suggestion = app.buttons["Add awning"]
        XCTAssertTrue(suggestion.exists)
        XCTAssertLessThanOrEqual(suggestion.frame.maxY, app.keyboards.firstMatch.frame.minY, "The keyboard covers the suggestions")
        attach(app, "One photo – add a tag")
        field.typeText("Hand-painted\n")
        XCTAssertTrue(app.buttons["Remove hand-painted"].waitForExistence(timeout: 3))
        app.textFields["tagging.newTag"].typeText("\n")  // An empty Return closes the field.
        let street = app.buttons["Remove street"].firstMatch
        XCTAssertTrue(app.staticTexts["tagging.position"].waitForExistence(timeout: 5), "The bar is back once the keyboard is gone")
        scrollClear(street, in: app)
        street.tap()
        XCTAssertTrue(app.buttons["Put back street"].waitForExistence(timeout: 3))
        attach(app, "One photo – tags")

        // Clear asks first, then puts the category back.
        app.buttons["tagging.clear"].tap()
        let clear = app.buttons["Clear changes"]
        XCTAssertTrue(clear.waitForExistence(timeout: 3))
        attach(app, "One photo – clear")
        clear.tap()
        XCTAssertTrue(app.buttons["tagging.clear"].waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["exp. said Shop"].exists)

        app.buttons["Next photo"].tap()
        XCTAssertTrue(app.staticTexts["Skipped by the filter"].waitForExistence(timeout: 3))
        app.buttons["tagging.filterOut"].tap()
        XCTAssertFalse(app.buttons["tagging.addMissed"].exists, "Filter out hides Experiences")
        attach(app, "One photo – skipped, filter out")
        // A swipe across the photo goes back.
        app.buttons["tagging.photo"].swipeRight()
        XCTAssertTrue(app.staticTexts["tagging.position"].label.hasPrefix("1 of"))
    }

    func testMarkingSeveralAndExporting() throws {
        let app = launch()
        openTagPhotos(app)
        XCTAssertFalse(app.buttons["tagPhotos.export"].exists, "No Export with nothing tagged")
        tapFilter("tagged", in: app) { $0.swipeLeft() }
        XCTAssertTrue(app.staticTexts["Nothing tagged yet"].waitForExistence(timeout: 3))
        attach(app, "Tag photos – nothing tagged")
        tapFilter("all", in: app) { $0.swipeRight() }

        app.buttons["tagPhotos.select"].tap()
        XCTAssertFalse(app.buttons["tagPhotos.filterOut"].isEnabled)
        let photos = app.buttons.matching(identifier: "tagPhotos.photo")
        // A drag across the first row picks all three.
        photos.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: photos.element(boundBy: 2).coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
        XCTAssertTrue(app.navigationBars["3 selected"].waitForExistence(timeout: 3))
        attach(app, "Tag photos – selecting")
        app.buttons["tagPhotos.filterOut"].tap()
        XCTAssertTrue(app.staticTexts["3 photos marked Filter out."].waitForExistence(timeout: 3))
        attach(app, "Tag photos – marked, with Undo")
        app.buttons["toast.undo"].tap()
        XCTAssertTrue(app.buttons["tagPhotos.export"].waitForNonExistence(timeout: 3), "Undo leaves nothing tagged")

        app.buttons["tagPhotos.select"].tap()
        photos.element(boundBy: 1).tap()
        app.buttons["tagPhotos.keep"].tap()
        // The toast slides up over Export, so a tap before it settles lands on the toast.
        XCTAssertTrue(app.staticTexts["1 photo marked Keep."].waitForExistence(timeout: 3))
        sleep(1)
        app.buttons["tagPhotos.export"].tap()
        let share = app.buttons["export.share"]
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        sleep(1)
        attach(app, "Export for Claude")
        share.tap()
        let sheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 30), "The share sheet opens with the file")
        attach(app, "Export – share sheet")
        // Closing it without sharing leaves the photo not shared yet.
        let close = app.buttons["Close"].firstMatch
        // iOS 27 shows it as a popup without Close: tap outside it.
        if close.exists { close.tap() } else { app.descendants(matching: .any)["PopoverDismissRegion"].firstMatch.tap() }
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Not shared yet (1)"].waitForExistence(timeout: 3))
    }

    /// An old photo that can't be loaded, moving from Notes to another field, and a file that can't be made.
    func testUncheckedPhotoAndFailedExport() throws {
        let app = launch(arguments: ["-uitest.exportFails", "YES"])
        openTagPhotos(app)
        let photos = app.buttons.matching(identifier: "tagPhotos.photo")
        photos.element(boundBy: photos.count - 1).tap()
        XCTAssertTrue(app.staticTexts["Couldn’t check it"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Read, nothing found"].exists)
        attach(app, "One photo – couldn’t check")
        app.buttons["tagging.keep"].tap()

        // The keyboard is already up, from Notes, when the new row appears.
        let notes = app.descendants(matching: .any)["tagging.notes"].firstMatch
        scrollClear(notes, in: app)
        notes.tap()
        notes.typeText("A sign")
        let addMissed = app.buttons["tagging.addMissed"]
        for _ in 0..<4 where !addMissed.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        addMissed.tap()
        let name = app.textFields["tagging.missedName"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        sleep(1)  // The list scrolls the row clear of the keyboard.
        XCTAssertLessThanOrEqual(name.frame.maxY, app.keyboards.firstMatch.frame.minY, "The keyboard covers the row")
        attach(app, "One photo – from notes to one exp. missed")
        name.typeText("\n")  // An empty name drops the row.
        XCTAssertTrue(name.waitForNonExistence(timeout: 3))
        app.navigationBars.buttons.firstMatch.tap()

        app.buttons["tagPhotos.export"].tap()
        app.buttons["export.share"].tap()
        XCTAssertTrue(app.buttons["Try again"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["export.share"].exists, "Only Try again")
        attach(app, "Export – file couldn’t be made")
    }

    func testPanelInExperienceDetailFollowsTheSwitch() throws {
        let app = launch(tagging: false)
        app.tabBars.buttons["Settings"].tap()
        let toggle = app.switches["settings.photoTagging"]
        for _ in 0..<6 where !toggle.isHittable { app.swipeUp() }
        XCTAssertFalse(app.buttons["settings.tagPhotos"].exists, "Off by default hides everything")
        app.tabBars.buttons["To-do"].tap()
        app.staticTexts["Hollow Oak"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["What it is"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["tagging.stage"].exists)
        app.terminate()

        app.launchArguments += ["-developer.photoTagging", "YES"]
        app.launch()
        app.tabBars.buttons["To-do"].tap()
        app.staticTexts["Hollow Oak"].firstMatch.tap()
        let stage = app.staticTexts["tagging.stage"]
        for _ in 0..<3 where !stage.exists { app.swipeUp() }
        XCTAssertTrue(stage.waitForExistence(timeout: 5), "The panel shows under the photo")
        attach(app, "Experience detail – photo tagging")
    }

    /// Scrolls the list until an element is above the floating previous/next bar, which would take its tap.
    private func scrollClear(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let bar = app.staticTexts["tagging.position"]
        let limit = (bar.exists ? bar.frame.minY : app.frame.maxY - 80) - 30
        // Short drags, held at the end so the list doesn't fling past.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        for _ in 0..<8 where !element.exists || element.frame.maxY > limit {
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(element.exists && element.frame.maxY <= limit, "Not clear of the bar: \(element)", file: file, line: line)
    }

    /// The filter chips scroll sideways: brings one on screen, then taps it.
    private func tapFilter(_ name: String, in app: XCUIApplication, swipe: (XCUIElement) -> Void) {
        let chip = app.buttons["tagPhotos.filter.\(name)"]
        for _ in 0..<4 where !(chip.exists && app.frame.contains(chip.frame)) {
            // Swipe on a chip: the scroll view reaches up under the navigation bar, which would take a swipe at its middle.
            swipe(app.buttons["tagPhotos.filter.nothingFound"])
        }
        chip.tap()
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
