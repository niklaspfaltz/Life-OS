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
final class AccessibilityAuditTests: XCTestCase {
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
        audit(app, screen: "Onboarding", into: &findings)
        skip.tap()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10), "Tab bar did not appear")
        for tab in Self.tabs {
            tabBar.buttons[tab].tap()
            audit(app, screen: tab, into: &findings)
        }

        tabBar.buttons["More"].tap()
        XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 5))
        audit(app, screen: "More", into: &findings)
        for module in Self.moreModules {
            open(app, app.buttons[module].firstMatch, expecting: module)
            audit(app, screen: module, into: &findings)
            if module == "Insights" { diagnoseAfterScrolling(app, screen: module, into: &findings) }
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

    /// The audit's Dynamic Type checks predict from the default text size. This test runs the app
    /// at the largest accessibility text size and checks that no text is cut off there.
    @MainActor
    func testLargestTextSizeKeepsTextWhole() throws {
        let app = launchForUITests(arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        var findings = AuditFindings()
        let largest = "largest text"

        let skip = app.buttons["Skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 30), "Onboarding did not appear")
        audit(app, screen: "Onboarding, \(largest)", types: .textClipped, into: &findings)
        printScreenshot(app, "Onboarding, \(largest)")
        skip.tap()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10), "Tab bar did not appear")
        for tab in Self.tabs {
            tabBar.buttons[tab].tap()
            audit(app, screen: "\(tab), \(largest)", types: .textClipped, into: &findings)
            printScreenshot(app, "\(tab), \(largest)")
        }
        tabBar.buttons["More"].tap()
        XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 5))
        audit(app, screen: "More, \(largest)", types: .textClipped, into: &findings)
        printScreenshot(app, "More, \(largest)")
        for module in Self.moreModules {
            let row = app.buttons[module].firstMatch
            reveal(app, row)
            open(app, row, expecting: module)
            audit(app, screen: "\(module), \(largest)", types: .textClipped, into: &findings)
            printScreenshot(app, "\(module), \(largest)")
            goBack(app, to: "More")
        }

        for finding in findings.failures { print("ACCESSIBILITY (largest text): \(finding)") }
        for finding in findings.underSystemBars { print("ACCESSIBILITY (largest text, under system bars, not failing): \(finding)") }
        XCTAssertTrue(findings.failures.isEmpty, "\(findings.failures.count) issue(s) at the largest text size:\n\(findings.report)")
    }

    /// Diagnostic only: audits the screen's text checks again after scrolling, to tell findings
    /// that follow the content from findings that depend on where it sits on screen.
    @MainActor
    private func diagnoseAfterScrolling(_ app: XCUIApplication, screen: String, into findings: inout AuditFindings) {
        app.swipeUp()
        var failures: [String] = []
        var underBars: [String] = []
        do {
            try runAudit(app, screen: "\(screen), scrolled", bars: systemBarFrames(app), types: [.textClipped, .dynamicType],
                         failures: &failures, underBars: &underBars)
        } catch {
            failures.append("[\(screen), scrolled] audit could not run: \(error.localizedDescription)")
        }
        findings.notes += failures.map { "diagnostic \($0)" }
        findings.notes += underBars.map { "diagnostic, under bars: \($0)" }
        printScreenshot(app, "\(screen), scrolled")
        app.swipeDown()
    }

    @MainActor
    private func audit(_ app: XCUIApplication, screen: String, types: XCUIAccessibilityAuditType = .all,
                       into findings: inout AuditFindings) {
        let bars = systemBarFrames(app)
        var failures: [String] = []
        var underBars: [String] = []
        // The audit occasionally times out on a busy CI machine; one retry, then it counts as a failure.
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
        findings.failures += failures
        findings.underSystemBars += underBars
        if !failures.isEmpty { printScreenshot(app, "audit \(screen)") }
        if !bars.isEmpty {
            findings.notes.append("[\(screen)] system zones: " + bars.map(Self.describe).joined(separator: ", "))
        }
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
    var notes: [String] = []

    var report: String {
        var sections = [failures.isEmpty ? "No accessibility issues." : failures.joined(separator: "\n")]
        if !underSystemBars.isEmpty {
            sections.append("Under system bars (not failing):\n" + underSystemBars.joined(separator: "\n"))
        }
        if !notes.isEmpty { sections.append(notes.joined(separator: "\n")) }
        return sections.joined(separator: "\n\n")
    }
}
