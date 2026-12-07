import XCTest

/// Walks through the app with sample data and prints a screenshot of each screen to the log
/// (`SCREENSHOT` lines, see `printScreenshot`). CI runs it on its own, once in light and once
/// in dark mode (`TOUR_APPEARANCE`), while recording the Simulator screen.
final class ScreenshotTourTests: XCTestCase {
    private var appearance: String { ProcessInfo.processInfo.environment["TOUR_APPEARANCE"] ?? "light" }
    private var index = 0

    @MainActor
    func testTour() throws {
        let app = launchForUITests(arguments: ["--demo-data"])

        let skip = app.buttons["Skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 30), "Onboarding did not appear")
        shoot(app, "Onboarding")
        skip.tap()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10), "Tab bar did not appear")
        for tab in Self.tabs {
            tabBar.buttons[tab].tap()
            shoot(app, tab)
            if tab == "Home" || tab == "Planner" {
                app.swipeUp()
                shoot(app, "\(tab), scrolled")
                app.swipeDown()
            }
        }

        tabBar.buttons["More"].tap()
        XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 5))
        shoot(app, "More")
        for module in Self.moreModules {
            open(app, app.buttons[module].firstMatch, expecting: module)
            shoot(app, module)
            if ["Health", "Habits", "Goals", "Insights", "Settings"].contains(module) {
                app.swipeUp()
                shoot(app, "\(module), scrolled")
            }
            if module == "My modules" {
                let water = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Water'")).firstMatch
                if water.waitForExistence(timeout: 3) {
                    open(app, water, expecting: "Water")
                    shoot(app, "Water module")
                    goBack(app, to: "My modules")
                }
            }
            goBack(app, to: "More")
        }
    }

    @MainActor
    private func shoot(_ app: XCUIApplication, _ name: String) {
        waitForSettledScreen(app)
        index += 1
        printScreenshot(app, "\(appearance) \(String(format: "%02d", index)) \(name)", width: 603)
        // A moment on each screen for the screen recording.
        Thread.sleep(forTimeInterval: 1)
    }
}
