import XCTest

/// Runs Xcode's accessibility audit (contrast, Dynamic Type, clipped text, hit regions,
/// element descriptions, traits) on every main screen. All findings of one run are
/// collected and reported together, so one CI run shows the whole list.
///
/// One exception: iOS draws the status bar, navigation bar, tab bar, toolbars and search fields
/// over the content that scrolls beneath them. On iOS 26 it also fades content in a band next to
/// the bars (the scroll-edge effect; measured in CI: text 21 pt above the tab bar still fails) and
/// the toolbar buttons' glass casts a shadow just below the navigation bar. Contrast,
/// clipped-text and Dynamic Type findings on elements in those zones describe these system
/// effects (or the bars' own system-drawn controls, such as search fields), not STANDARD's views.
/// They are listed in the report, with their frames, but do not fail the test. Every other
/// finding fails it.
///
/// Text size: at the default size the clipped-text and Dynamic Type audits only predict what
/// happens at larger sizes. In CI these predictions flagged the same texts wherever they sat
/// on screen, while the app run at the largest size showed them whole and scaled (screenshots
/// in the log). So those two audits run where they can observe instead of predict: on every
/// screen at the largest accessibility text size (`testLargestTextSize…`), failing the same way
/// when a second audit of the screen confirms the finding (see `audit`). Text with a fixed point
/// size is also caught without the app running, by scripts/check-dynamic-type.py (CI job
/// "Static checks"), including on screens this tour does not open.
final class AccessibilityAuditTests: XCTestCase {
    /// Everything except the two text-size audits, which run at the largest size.
    private static let defaultSizeTypes = XCUIAccessibilityAuditType.all.subtracting([.textClipped, .dynamicType])
    private static let largestSizeTypes: XCUIAccessibilityAuditType = [.textClipped, .dynamicType]
    private static let systemBarTypes: XCUIAccessibilityAuditType = [.contrast, .textClipped, .dynamicType]
    /// Extent of the system's fade and shadow next to the bars (see above).
    private static let belowNavigationBar: CGFloat = 24
    private static let aboveTabBar: CGFloat = 44

    @MainActor
    func testMainScreensPassAccessibilityAudit() throws {
        let app = launchForUITests()
        var findings = AuditFindings()

        let skip = app.buttons["Skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 30), "Onboarding did not appear")
        audit(app, screen: "Onboarding", types: Self.defaultSizeTypes, into: &findings)
        skip.tap()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10), "Tab bar did not appear")
        for tab in Self.tabs {
            tabBar.buttons[tab].tap()
            audit(app, screen: tab, types: Self.defaultSizeTypes, into: &findings)
        }
        auditDayPlanner(app, screen: "Day planner", types: Self.defaultSizeTypes, into: &findings)

        tabBar.buttons["More"].tap()
        XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 5))
        audit(app, screen: "More", types: Self.defaultSizeTypes, into: &findings)
        for module in Self.moreModules {
            let row = app.buttons[module].firstMatch
            reveal(app, row)
            open(app, row, expecting: module)
            audit(app, screen: module, types: Self.defaultSizeTypes, into: &findings)
            goBack(app, to: "More")
        }

        let report = findings.report
        let attachment = XCTAttachment(string: report)
        attachment.name = "Accessibility audit"
        attachment.lifetime = .keepAlways
        add(attachment)
        for finding in findings.failures { print("ACCESSIBILITY: \(finding)") }
        for finding in findings.underSystemBars { print("ACCESSIBILITY (under system bars, not failing): \(finding)") }
        for note in findings.notes { print("ACCESSIBILITY (notes): \(note)") }
        XCTAssertTrue(findings.failures.isEmpty, "\(findings.failures.count) accessibility issue(s):\n\(report)")
    }

    /// Runs the app at the largest accessibility text size and audits every screen for text that
    /// is cut off or does not scale.
    @MainActor
    func testLargestTextSizeKeepsTextWhole() throws {
        let app = launchForUITests(arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        var findings = AuditFindings()
        let largest = "largest text"

        let skip = app.buttons["Skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 30), "Onboarding did not appear")
        audit(app, screen: "Onboarding, \(largest)", types: Self.largestSizeTypes, into: &findings)
        printScreenshot(app, "Onboarding, \(largest)")
        skip.tap()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10), "Tab bar did not appear")
        for tab in Self.tabs {
            tabBar.buttons[tab].tap()
            audit(app, screen: "\(tab), \(largest)", types: Self.largestSizeTypes, into: &findings)
            printScreenshot(app, "\(tab), \(largest)")
        }
        auditDayPlanner(app, screen: "Day planner, \(largest)", types: Self.largestSizeTypes, into: &findings)
        tabBar.buttons["More"].tap()
        XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 5))
        audit(app, screen: "More, \(largest)", types: Self.largestSizeTypes, into: &findings)
        printScreenshot(app, "More, \(largest)")
        for module in Self.moreModules {
            let row = app.buttons[module].firstMatch
            reveal(app, row)
            if module == "Settings" { printScreenshot(app, "More, \(largest), Settings row") }
            open(app, row, expecting: module)
            audit(app, screen: "\(module), \(largest)", types: Self.largestSizeTypes, into: &findings)
            printScreenshot(app, "\(module), \(largest)")
            goBack(app, to: "More")
        }

        for finding in findings.failures { print("ACCESSIBILITY (largest text): \(finding)") }
        for finding in findings.underSystemBars { print("ACCESSIBILITY (largest text, under system bars, not failing): \(finding)") }
        for finding in findings.notReproduced { print("ACCESSIBILITY (largest text, not reproduced, not failing): \(finding)") }
        XCTAssertTrue(findings.failures.isEmpty, "\(findings.failures.count) issue(s) at the largest text size:\n\(findings.report)")
    }

    /// The day planner opens by itself in the morning (not in UI tests); here it is opened from
    /// the planner's toolbar.
    @MainActor
    private func auditDayPlanner(_ app: XCUIApplication, screen: String, types: XCUIAccessibilityAuditType,
                                 into findings: inout AuditFindings) {
        app.tabBars.firstMatch.buttons["Planner"].tap()
        let open = app.buttons["Day planner"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5), "The planner has no Day planner button")
        open.tap()
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5), "The day planner did not open")
        audit(app, screen: screen, types: types, into: &findings)
        printScreenshot(app, screen)
        done.tap()
    }

    @MainActor
    private func audit(_ app: XCUIApplication, screen: String, types: XCUIAccessibilityAuditType,
                       into findings: inout AuditFindings) {
        // An audit taken during a push or tab transition sees text and backgrounds out of step.
        waitForSettledScreen(app)
        let bars = systemBarFrames(app)
        let first = auditOnce(app, screen: screen, bars: bars, types: types)
        var failures = first.failures
        // The text-size audits watch the app re-render while they change the text size. On a busy
        // CI machine they sometimes look before the text has scaled and report text styles that do
        // scale as "partially unsupported": one run flagged Focus, Settings and a section header,
        // the run before did not, with the same code. So their findings count when a second audit
        // of the settled screen reports them again; the others are listed, not failing.
        if types.isSubset(of: Self.largestSizeTypes), !failures.isEmpty {
            // The first audit changes the text size and back; lists measure their rows again a
            // moment later. 5bf3b17 flagged Habits, My modules and Travel in both audits taken
            // right after one another, while 21fab36 flagged none of them with the same code.
            Thread.sleep(forTimeInterval: 2)
            waitForSettledScreen(app)
            let again = Set(auditOnce(app, screen: screen, bars: bars, types: types).failures)
            findings.notReproduced += failures.filter { !again.contains($0) }
            failures = failures.filter { again.contains($0) }
            // 1e67865 (run 49140641209): both audits, 2 s apart, flagged text styles on Insights
            // ("Tasks completed", the week) as not scaling, while the screenshot shows them at the
            // largest size; 0f50af2 with the same code flagged nothing there. A third look after a
            // longer pause: text that does not scale is flagged every time.
            if !failures.isEmpty {
                Thread.sleep(forTimeInterval: 6)
                waitForSettledScreen(app)
                let third = Set(auditOnce(app, screen: screen, bars: bars, types: types).failures)
                findings.notReproduced += failures.filter { !third.contains($0) }
                failures = failures.filter { third.contains($0) }
            }
        }
        findings.failures += failures
        findings.underSystemBars += first.underBars
        if !failures.isEmpty { printScreenshot(app, "audit \(screen)") }
        // A finding the audit gives no element for has no frame to place it by (21fab36: "Text
        // clipped" on More at the largest size, on a screen identical to the run before). The
        // element tree shows what the screen held, including rows loaded below the fold.
        if failures.contains(where: { !$0.contains(" at (") }) {
            for line in app.debugDescription.split(separator: "\n").prefix(400) {
                print("DIAGNOSTIC [audit \(screen)] \(line)")
            }
        }
        if !bars.isEmpty {
            findings.notes.append("[\(screen)] system zones: " + bars.map(Self.describe).joined(separator: ", "))
        }
    }

    /// One audit of the screen. It occasionally times out on a busy CI machine; one retry, then
    /// that counts as a failure.
    @MainActor
    private func auditOnce(_ app: XCUIApplication, screen: String, bars: [CGRect],
                           types: XCUIAccessibilityAuditType) -> (failures: [String], underBars: [String]) {
        var failures: [String] = []
        var underBars: [String] = []
        for attempt in 1...2 {
            failures = []
            underBars = []
            do {
                try runAudit(app, screen: screen, bars: bars, types: types, failures: &failures, underBars: &underBars)
                break
            } catch {
                if attempt == 2 { failures.append("[\(screen)] audit could not run: \(error.localizedDescription)") }
            }
        }
        return (failures, underBars)
    }

    @MainActor
    private func runAudit(_ app: XCUIApplication, screen: String, bars: [CGRect], types: XCUIAccessibilityAuditType = .all,
                          failures: inout [String], underBars: inout [String]) throws {
        // Collect first and look the elements up afterwards: queries inside the handler count
        // against the audit's time limit.
        var issues: [XCUIAccessibilityAuditIssue] = []
        try app.performAccessibilityAudit(for: types) { issue in
            issues.append(issue)
            return true // collected; asserted once at the end
        }
        for issue in issues {
            let element = issue.element
            let names = [element?.identifier, element?.label].compactMap { $0 }.filter { !$0.isEmpty }
            let frame = (element?.exists ?? false) ? element?.frame : nil
            var line = "[\(screen)] \(issue.compactDescription)"
            if !names.isEmpty { line += " — \(names.joined(separator: " / "))" }
            if let frame { line += " at \(Self.describe(frame))" }
            // Search fields are UIKit's own control (UISearchBarTextField), drawn in the bar.
            let systemDrawn = element?.elementType == .searchField
                || issue.detailedDescription.contains("UISearchBarTextField")
                || (frame.map { frame in bars.contains { $0.intersects(frame) } } ?? false)
            if systemDrawn, Self.systemBarTypes.contains(issue.auditType) {
                underBars.append(line)
            } else {
                failures.append(line + " | \(issue.detailedDescription)")
            }
        }
    }

    /// Zones the system draws over: from the top of the screen (status bar) to just below each
    /// navigation bar, from just above each tab bar or toolbar to the bottom, and search fields.
    @MainActor
    private func systemBarFrames(_ app: XCUIApplication) -> [CGRect] {
        func frames(_ query: XCUIElementQuery) -> [CGRect] {
            query.allElementsBoundByIndex.filter(\.exists).map(\.frame).filter { !$0.isEmpty }
        }
        let top = frames(app.navigationBars).map {
            CGRect(x: $0.minX, y: 0, width: $0.width, height: $0.maxY + Self.belowNavigationBar)
        }
        let bottom = (frames(app.tabBars) + frames(app.toolbars)).map {
            CGRect(x: $0.minX, y: $0.minY - Self.aboveTabBar, width: $0.width, height: $0.height + Self.aboveTabBar)
        }
        return top + bottom + frames(app.searchFields)
    }

    private static func describe(_ frame: CGRect) -> String {
        "(\(Int(frame.minX)), \(Int(frame.minY)), \(Int(frame.width))×\(Int(frame.height)))"
    }
}

private struct AuditFindings {
    var failures: [String] = []
    var underSystemBars: [String] = []
    /// Text-size findings a second audit of the same screen did not report again.
    var notReproduced: [String] = []
    var notes: [String] = []

    var report: String {
        var sections = [failures.isEmpty ? "No accessibility issues." : failures.joined(separator: "\n")]
        if !underSystemBars.isEmpty {
            sections.append("Under system bars (not failing):\n" + underSystemBars.joined(separator: "\n"))
        }
        if !notReproduced.isEmpty {
            sections.append("Not reproduced by a second audit (not failing):\n" + notReproduced.joined(separator: "\n"))
        }
        if !notes.isEmpty { sections.append(notes.joined(separator: "\n")) }
        return sections.joined(separator: "\n\n")
    }
}
