import XCTest

/// Shared helpers for the UI tests: launch with in-memory data and move between screens.
extension XCTestCase {
    /// The tab bar's tabs and the modules listed under More, in the order the app shows them.
    static let tabs = ["Home", "Planner", "Tasks", "Journal"]
    static let moreModules = ["Health", "Habits", "Collector", "Knowledge", "Goals", "Focus", "Insights", "Assistant", "Settings"]

    @MainActor
    func launchForUITests() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        // Nothing here should ask for a permission; decline if something does.
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for label in ["Don’t Allow", "Don't Allow", "Not Now", "Cancel"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        app.launch()
        return app
    }

    @MainActor
    func open(_ app: XCUIApplication, _ element: XCUIElement, expecting title: String, name: String? = nil) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), "Missing row for \(title)")
        element.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), "\(title) did not open")
        if let name { capture(app, name) }
    }

    @MainActor
    func goBack(_ app: XCUIApplication, to title: String) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), "Did not return to \(title)")
    }

    @MainActor
    func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
