import XCTest

/// iOS permission prompts are drawn by SpringBoard, not by exp. These helpers answer them the same
/// way on a fresh simulator (CI) and on one that has been used for months.
///
/// Tests that touch Photos call `resetPhotosAuthorization` before launching, so iOS always shows its
/// own prompt first, instead of the test taking a different path depending on the simulator's history.
extension XCTestCase {
    /// Puts Photos back to "not asked yet" for exp. Call before `app.launch()`; iOS kills a running app.
    func resetPhotosAuthorization(_ app: XCUIApplication) {
        app.resetAuthorizationStatus(for: .photos)
    }

    /// Gives exp. real full access to Photos, through onboarding, and quits it again.
    func grantFullPhotoAccess(file: StaticString = #filePath, line: UInt = #line) {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "NO", "-sources.photos", "NO"]
        resetPhotosAuthorization(app)
        app.launch()
        for title in ["Get started", "Continue"] {
            XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 5), "No \(title)", file: file, line: line)
            app.buttons[title].tap()
        }
        allowFullPhotoAccess(file: file, line: line)
        app.terminate()
    }

    /// Waits for iOS's Photos prompt and taps Allow Full Access. Fails the test if the prompt
    /// doesn't appear or doesn't go away, so a stuck alert can't cover the app for the tests after it.
    func allowFullPhotoAccess(file: StaticString = #filePath, line: UInt = #line) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // Match the allow button itself, by its stable identifier or its label. The prompt isn't always
        // exposed as an Alert (iOS 27.3 draws it differently), and iOS 27 nests a copy of each button
        // inside the button, so always take the first match.
        let allow = springboard.buttons.matching(NSPredicate(
            format: "identifier == %@ OR label IN %@",
            "kTCCServicePhotos-allow-button", ["Allow Full Access", "Allow Access to All Photos"]
        )).firstMatch

        // On a busy CI simulator the prompt has taken 12 s to show up.
        XCTAssertTrue(allow.waitForExistence(timeout: 20), "iOS Photos prompt did not appear", file: file, line: line)
        // A tap that lands while the prompt is still animating in is dropped, so tap again if it stays.
        var gone = false
        for _ in 0..<3 where !gone {
            if allow.exists { allow.tap() }
            gone = allow.waitForNonExistence(timeout: 4)
        }
        XCTAssertTrue(gone, "iOS Photos prompt is still on screen", file: file, line: line)
    }
}
