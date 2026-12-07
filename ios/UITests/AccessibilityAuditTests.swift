import XCTest

/// Runs Xcode's accessibility audit (contrast, Dynamic Type, clipped text, hit regions,
/// element descriptions, traits) on every main screen. All findings of one run are
/// collected and reported together, so one CI run shows the whole list.
final class AccessibilityAuditTests: XCTestCase {
    @MainActor
    func testMainScreensPassAccessibilityAudit() throws {
        let app = launchForUITests()
        var findings: [String] = []

        let skip = app.buttons["Skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 30), "Onboarding did not appear")
        findings += audit(app, screen: "Onboarding")
        skip.tap()

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 10), "Tab bar did not appear")
        for tab in Self.tabs {
            tabBar.buttons[tab].tap()
            findings += audit(app, screen: tab)
        }

        tabBar.buttons["More"].tap()
        XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 5))
        findings += audit(app, screen: "More")
        for module in Self.moreModules {
            open(app, app.buttons[module].firstMatch, expecting: module)
            findings += audit(app, screen: module)
            goBack(app, to: "More")
        }

        let report = findings.isEmpty ? "No accessibility issues." : findings.joined(separator: "\n")
        let attachment = XCTAttachment(string: report)
        attachment.name = "Accessibility audit"
        attachment.lifetime = .keepAlways
        add(attachment)
        for finding in findings { print("ACCESSIBILITY: \(finding)") }
        XCTAssertTrue(findings.isEmpty, "\(findings.count) accessibility issue(s):\n\(report)")
    }

    @MainActor
    private func audit(_ app: XCUIApplication, screen: String) -> [String] {
        var issues: [String] = []
        do {
            try app.performAccessibilityAudit(for: .all) { issue in
                let element = issue.element
                let names = [element?.identifier, element?.label].compactMap { $0 }.filter { !$0.isEmpty }
                let target = names.isEmpty ? "" : " — \(names.joined(separator: " / "))"
                issues.append("[\(screen)] \(issue.compactDescription)\(target)")
                return true // collected; asserted once at the end
            }
        } catch {
            issues.append("[\(screen)] audit could not run: \(error.localizedDescription)")
        }
        return issues
    }
}
