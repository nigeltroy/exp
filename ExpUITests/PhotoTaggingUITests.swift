import XCTest

/// Photo tagging with the simulator's own photos, seeded in every stage (`-uitest.seedTagging`). Needs real full
/// access, granted through onboarding's Photos card. Screens for the PR.
final class PhotoTaggingUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(tagging: Bool = true) -> XCUIApplication {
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
        app.launchArguments += ["-onboarding.completed", "YES", "-sources.photos", "NO", "-scan.range", "all",
                                "-uitest.seedExperiences", "YES", "-uitest.seedTagging", "YES", "-uitest.toastSeconds", "15",
                                "-developer.photoTagging", tagging ? "YES" : "NO"]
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
        for _ in 0..<3 where !category.isHittable { app.swipeUp() }
        category.tap()
        app.buttons["Café"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["exp. said Shop"].waitForExistence(timeout: 3))
        attach(app, "One photo – new category")

        let addMissed = app.buttons["tagging.addMissed"]
        for _ in 0..<3 where !addMissed.isHittable { app.swipeUp() }
        addMissed.tap()
        let name = app.textFields["tagging.missedName"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.typeText("Marrow Kitchen")
        attach(app, "One photo – add one exp. missed")
        name.typeText("\n")
        XCTAssertTrue(app.staticTexts["Added by you"].waitForExistence(timeout: 3))

        let addTag = app.buttons["tagging.addTag"]
        for _ in 0..<3 where !addTag.isHittable { app.swipeUp() }
        addTag.tap()
        let field = app.textFields["tagging.newTag"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        attach(app, "One photo – add a tag")
        field.typeText("Hand-painted\n")
        XCTAssertTrue(app.buttons["Remove hand-painted"].waitForExistence(timeout: 3))
        app.textFields["tagging.newTag"].typeText("\n")  // An empty Return closes the field.
        app.buttons["Remove street"].firstMatch.tap()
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
        app.buttons["tagPhotos.filter.tagged"].tap()
        XCTAssertTrue(app.staticTexts["Nothing tagged yet"].waitForExistence(timeout: 3))
        attach(app, "Tag photos – nothing tagged")
        app.buttons["tagPhotos.filter.all"].tap()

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
        if close.exists { close.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap() }
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Not shared yet (1)"].waitForExistence(timeout: 3))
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

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
