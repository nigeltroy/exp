import XCTest

/// The To-do and Settings titles sit halfway between iOS 27's toolbar row (title top at 62 pt on an
/// iPhone 18 Pro) and its default large-title position (119 pt): about 90 pt.
final class TabTitleUITests: XCTestCase {
    func testTabTitlesSitHalfwayDown() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-onboarding.completed", "YES"]
        app.launch()

        for tab in ["To-do", "Settings"] {
            app.tabBars.buttons[tab].tap()
            let title = app.navigationBars[tab].staticTexts[tab]
            XCTAssertTrue(title.waitForExistence(timeout: 5), "\(tab) title missing")
            let top = title.frame.minY
            XCTAssertEqual(top, 90, accuracy: 6, "\(tab) title top is at \(top) pt; aim for about 90 pt")

            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "\(tab) – title"
            shot.lifetime = .keepAlways
            add(shot)

            // Scrolled: content must pass under the bar, not over the title.
            app.swipeUp()
            let scrolled = XCTAttachment(screenshot: app.screenshot())
            scrolled.name = "\(tab) – title scrolled"
            scrolled.lifetime = .keepAlways
            add(scrolled)
            app.swipeDown()
        }
    }
}
