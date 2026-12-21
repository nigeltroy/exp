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

    /// Waits for iOS's Photos prompt and taps Allow Full Access. Fails the test if the prompt
    /// doesn't appear or doesn't go away, so a stuck alert can't cover the app for the tests after it.
    func allowFullPhotoAccess(file: StaticString = #filePath, line: UInt = #line) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // iOS 27 nests a copy of each button inside the button, so always take the first match.
        let byID = springboard.buttons["kTCCServicePhotos-allow-button"].firstMatch
        let byLabel = springboard.buttons.matching(
            NSPredicate(format: "label IN %@", ["Allow Full Access", "Allow Access to All Photos"])
        ).firstMatch
        let alert = springboard.alerts.firstMatch

        XCTAssertTrue(alert.waitForExistence(timeout: 5), "iOS Photos prompt did not appear", file: file, line: line)
        let allow = byID.exists ? byID : byLabel
        XCTAssertTrue(allow.waitForExistence(timeout: 2), "No Allow Full Access button on the Photos prompt",
                      file: file, line: line)
        allow.tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5), "iOS Photos prompt is still on screen",
                      file: file, line: line)
    }
}
