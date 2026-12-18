import XCTest

/// Launches STANDARD with in-memory data (`--uitesting`) and opens every screen once.
/// Screenshots are kept in the result bundle; CI uploads them as an artifact.
final class SmokeTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testEveryScreenOpens() throws {
        let app = launchForUITests()
        let skip = app.buttons["Skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 30), "Onboarding did not appear")
        capture(app, "01 Onboarding")
        skip.tap()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10), "Tab bar did not appear")
        for (index, tab) in Self.tabs.enumerated() {
            let button = tabBar.buttons[tab]
            XCTAssertTrue(button.exists, "Missing tab \(tab)")
            button.tap()
            capture(app, "0\(index + 2) \(tab)")
        }

        tabBar.buttons["More"].tap()
        XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 5))
        capture(app, "06 More")
        for (index, module) in Self.moreModules.enumerated() {
            let row = app.buttons[module].firstMatch
            reveal(app, row)
            open(app, row, expecting: module, name: String(format: "%02d %@", index + 7, module))
            if module == "Settings" {
                openSettingsPages(app)
            }
            goBack(app, to: "More")
        }
    }

    @MainActor
    func testCreateTaskFromToday() throws {
        let app = launchForUITests()
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 30) { skip.tap() }

        app.tabBars.firstMatch.buttons["Tasks"].tap()
        let add = app.buttons["New task"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "No New task button")
        add.tap()

        let field = app.descendants(matching: .any).matching(identifier: "task.title").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "No title field")
        field.tap()
        field.typeText("Smoke test task")
        capture(app, "30 Task editor")
        app.buttons["Save"].tap()

        // Created from the Today view, the task is due today and stays in the list.
        XCTAssertTrue(app.staticTexts["Smoke test task"].waitForExistence(timeout: 5), "Created task is not listed")
        capture(app, "31 Task created")
    }

    /// Creates a module with one number field, records an entry and sees today's value.
    @MainActor
    func testCreateModuleAndRecordEntry() throws {
        let app = launchForUITests()
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 30) { skip.tap() }

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10), "Tab bar did not appear")
        tabBar.buttons["More"].tap()
        XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 5))
        open(app, app.buttons["My modules"].firstMatch, expecting: "My modules")
        app.buttons["New module"].firstMatch.tap()

        let name = app.textFields["module.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5), "No module name field")
        name.tap()
        name.typeText("Water")
        let addField = app.buttons["Add field"].firstMatch
        reveal(app, addField)
        addField.tap()

        let fieldName = app.textFields["field.name"]
        XCTAssertTrue(fieldName.waitForExistence(timeout: 5), "No field name")
        fieldName.tap()
        fieldName.typeText("Amount")
        let unit = app.textFields["field.unit"]
        unit.tap()
        unit.typeText("ml")
        capture(app, "40 Field editor")
        app.buttons["Done"].tap()
        capture(app, "41 Module editor")
        app.buttons["Save"].tap()

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Water'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "The new module is not listed")
        capture(app, "42 Module created")
        open(app, row, expecting: "Water")
        app.buttons["Add entry"].firstMatch.tap()

        let amount = app.textFields["entry.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5), "No amount field")
        amount.tap()
        amount.typeText("250")
        capture(app, "43 Entry editor")
        app.buttons["Save"].tap()

        let today = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '250 ml today'")).firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 5), "Today's value is not shown")
        capture(app, "44 Entry recorded")
    }

    /// Opens standby from Home, swipes to the next page and closes it again.
    @MainActor
    func testCalmHomeCanReturnToRegularHome() throws {
        let app = launchForUITests()
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 30) { skip.tap() }
        let calm = app.buttons["home.toggleCalm"].firstMatch
        XCTAssertTrue(calm.waitForExistence(timeout: 12))
        calm.tap()
        let quiet = app.staticTexts.matching(NSPredicate(format: "label == %@", "No appointments in the next 30 days.")).firstMatch
        XCTAssertTrue(quiet.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["home.edit"].exists)
        calm.tap()
        XCTAssertTrue(quiet.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["home.standby"].exists)
    }

    @MainActor
    func testStandbyOpensAndCloses() throws {
        let app = launchForUITests()
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 30) { skip.tap() }

        let standby = app.buttons["home.standby"].firstMatch
        XCTAssertTrue(standby.waitForExistence(timeout: 10), "No standby button on Home")
        standby.tap()
        let close = app.buttons["standby.close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), "Standby did not open")
        capture(app, "50 Standby flip clock")
        app.swipeLeft()
        capture(app, "51 Standby next page")
        // The controls hide four seconds after they show, and a tap shows them again. Wait
        // until they have hidden, so the tap below shows them for a full four seconds.
        let hidden = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: close)
        wait(for: [hidden], timeout: 10)
        app.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5), "Standby controls did not come back")
        close.tap()
        XCTAssertTrue(standby.waitForExistence(timeout: 5), "Standby did not close")
    }

    /// A standby link, as the Open Standby shortcut action sends it, opens standby above an
    /// editor that is open; closing standby returns to the editor with the text still there.
    @MainActor
    func testStandbyLinkOpensAboveAnEditorAndKeepsIt() throws {
        let app = launchForUITests()
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 30) { skip.tap() }

        app.tabBars.firstMatch.buttons["Tasks"].tap()
        let add = app.buttons["New task"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "No New task button")
        add.tap()
        let field = app.descendants(matching: .any).matching(identifier: "task.title").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "No title field")
        field.tap()
        field.typeText("Unsaved title")

        // Opened by the system, as the Shortcuts "Open URLs" action does. (`XCUIApplication.open`
        // would relaunch the app and lose the editor.) iOS may first ask "Open in STANDARD?", and
        // on a busy CI machine that prompt can take a while: confirm it whenever it shows.
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "standard://standby/weather")))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let confirm = springboard.buttons["Open"]
        let close = app.buttons["standby.close"].firstMatch
        let deadline = Date().addingTimeInterval(25)
        while !close.exists, Date() < deadline {
            if confirm.exists { confirm.tap() }
            _ = close.waitForExistence(timeout: 1)
        }
        guard close.exists else {
            printDiagnostics([springboard, app], "Standby link")
            XCTFail("Standby did not open from the link")
            return
        }
        capture(app, "53 Standby from a link")
        if !close.isHittable { app.tap() }
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), "The editor is gone after standby closed")
        XCTAssertEqual(field.value as? String, "Unsaved title", "The typed title was lost")
    }

    /// Creates a list from the Tasks filter menu.
    @MainActor
    func testCreateListFromTasks() throws {
        let app = launchForUITests()
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 30) { skip.tap() }

        app.tabBars.firstMatch.buttons["Tasks"].tap()
        let menu = app.buttons["Filter and sort"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "No filter menu")
        menu.tap()
        let newList = app.buttons["New list"].firstMatch
        XCTAssertTrue(newList.waitForExistence(timeout: 5), "No New list action")
        newList.tap()
        let name = app.textFields["newList.name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5), "No list name field")
        name.tap()
        name.typeText("Football")
        capture(app, "52 New list")
        app.buttons["Create"].tap()
        XCTAssertTrue(app.buttons["New task"].firstMatch.waitForExistence(timeout: 5), "List sheet did not close")
    }

    /// Settings → Help → Hands-on tour: the tour starts on Home, moves on when the user does what
    /// a step asks (Edit Home from a card's menu, then Done), follows the tab bar and ends.
    @MainActor
    func testHandsOnTourFollowsTheGestures() throws {
        let app = launchForUITests()
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 30) { skip.tap() }

        let settings = app.navigationBars.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "No Settings button on Home")
        settings.tap()
        let start = app.buttons["settings.handsOnTour"].firstMatch
        reveal(app, start)
        XCTAssertTrue(start.exists, "No Hands-on tour under Settings → Help")
        start.tap()

        // Back on Home, the first step asks to touch and hold a card.
        XCTAssertTrue(app.staticTexts["Touch and hold a card"].waitForExistence(timeout: 10), "The tour did not start on Home")
        printScreenshot(app, "Tour, touch and hold")
        let card = app.descendants(matching: .any).matching(identifier: "home.card.todayOverview").firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5), "No Today card on Home")
        card.press(forDuration: 1.2)
        // The card's menu, not the Edit Home button at the end of Home.
        let edit = app.buttons.matching(NSPredicate(format: "label == 'Edit Home' AND identifier != 'home.edit'")).firstMatch
        guard edit.waitForExistence(timeout: 5) else {
            printDiagnostics([app], "Card menu")
            XCTFail("The card's menu did not open")
            return
        }
        edit.tap()
        XCTAssertTrue(app.staticTexts["Arrange Home"].waitForExistence(timeout: 5), "Edit Home did not move the tour on")
        printScreenshot(app, "Tour, arrange Home")
        app.buttons["home.doneEditing"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Pull down to refresh"].waitForExistence(timeout: 5), "Done did not move the tour on")
        app.buttons["tour.next"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Ideas for your free time"].waitForExistence(timeout: 5), "Skip this step did not move the tour on")
        printScreenshot(app, "Tour, ideas")
        app.buttons["tour.next"].firstMatch.tap()

        // Then the tabs: the tour asks for the first one and follows the tab bar.
        XCTAssertTrue(app.staticTexts["Open Planner"].waitForExistence(timeout: 5), "No step for the first tab")
        let tabBar = app.tabBars.firstMatch
        tabBar.buttons["Planner"].tap()
        let planner = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'the wand to plan your day'")).firstMatch
        XCTAssertTrue(planner.waitForExistence(timeout: 5), "The tour did not follow to Planner")
        printScreenshot(app, "Tour, Planner")
        tabBar.buttons["Journal"].tap()
        let journal = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Template starts you off'")).firstMatch
        XCTAssertTrue(journal.waitForExistence(timeout: 5), "The tour did not skip ahead to Journal")

        app.buttons["tour.end"].firstMatch.tap()
        let tourCard = app.descendants(matching: .any).matching(identifier: "tour.card").firstMatch
        wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: tourCard)], timeout: 5)
    }

    @MainActor
    private func openSettingsPages(_ app: XCUIApplication) {
        let pages: [(XCUIElement, String)] = [
            (app.buttons["settings.connections"].firstMatch, "Connections"),
            (app.buttons["settings.look"].firstMatch, "Look"),
            (app.buttons["settings.layout"].firstMatch, "Home & tab bar"),
            (app.buttons["settings.journal"].firstMatch, "Journal"),
            (app.buttons["settings.standby"].firstMatch, "Standby"),
            (app.buttons["settings.faith"].firstMatch, "Faith"),
            (app.buttons["settings.planner"].firstMatch, "Planner"),
            (app.buttons["settings.health"].firstMatch, "Apple Health"),
            (app.buttons["settings.claude"].firstMatch, "Claude"),
        ]
        for (index, page) in pages.enumerated() {
            reveal(app, page.0)
            open(app, page.0, expecting: page.1, name: String(format: "%02d Settings %@", index + 20, page.1))
            goBack(app, to: "Settings")
        }
    }
}
