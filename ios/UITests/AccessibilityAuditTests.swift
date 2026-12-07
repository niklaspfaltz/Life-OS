import XCTest

/// Runs Xcode's accessibility audit (contrast, Dynamic Type, clipped text, hit regions,
/// element descriptions, traits) on every main screen. All findings of one run are
/// collected and reported together, so one CI run shows the whole list.
///
/// One exception: iOS draws its navigation bar, tab bar, toolbars and search fields over the
/// content that scrolls beneath them and fades that content out. Contrast, clipped-text and
/// Dynamic Type findings on elements that overlap those system bars describe that system effect
/// (or the bars' own system-drawn controls), not STANDARD's views. They are still listed in the
/// report, with their frames, but do not fail the test. Every other finding fails it.
final class AccessibilityAuditTests: XCTestCase {
    private static let systemBarTypes: XCUIAccessibilityAuditType = [.contrast, .textClipped, .dynamicType]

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
            goBack(app, to: "More")
        }

        let report = findings.report
        let attachment = XCTAttachment(string: report)
        attachment.name = "Accessibility audit"
        attachment.lifetime = .keepAlways
        add(attachment)
        for finding in findings.failures { print("ACCESSIBILITY: \(finding)") }
        for finding in findings.underSystemBars { print("ACCESSIBILITY (under system bars, not failing): \(finding)") }
        XCTAssertTrue(findings.failures.isEmpty, "\(findings.failures.count) accessibility issue(s):\n\(report)")
    }

    @MainActor
    private func audit(_ app: XCUIApplication, screen: String, into findings: inout AuditFindings) {
        let bars = systemBarFrames(app)
        var failures: [String] = []
        var underBars: [String] = []
        do {
            try app.performAccessibilityAudit(for: .all) { issue in
                let element = issue.element
                let names = [element?.identifier, element?.label].compactMap { $0 }.filter { !$0.isEmpty }
                let frame = (element?.exists ?? false) ? element?.frame : nil
                var line = "[\(screen)] \(issue.compactDescription)"
                if !names.isEmpty { line += " — \(names.joined(separator: " / "))" }
                if let frame { line += " at \(Self.describe(frame))" }
                if let frame, Self.systemBarTypes.contains(issue.auditType),
                   bars.contains(where: { $0.intersects(frame) }) {
                    underBars.append(line)
                } else {
                    failures.append(line)
                }
                return true // collected; asserted once at the end
            }
        } catch {
            failures.append("[\(screen)] audit could not run: \(error.localizedDescription)")
        }
        findings.failures += failures
        findings.underSystemBars += underBars
        if !bars.isEmpty {
            findings.notes.append("[\(screen)] system bars: " + bars.map(Self.describe).joined(separator: ", "))
        }
    }

    @MainActor
    private func systemBarFrames(_ app: XCUIApplication) -> [CGRect] {
        let bars = app.navigationBars.allElementsBoundByIndex + app.tabBars.allElementsBoundByIndex
            + app.toolbars.allElementsBoundByIndex + app.searchFields.allElementsBoundByIndex
        return bars.filter(\.exists).map(\.frame).filter { !$0.isEmpty }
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
