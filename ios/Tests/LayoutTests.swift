import Foundation
import XCTest
import StandardCore
import StandardData
import StandardIntegrations

/// The look and layout on the device: a change Claude proposes waits for the user, the
/// approved change is kept for undo and shared with Claude, and undo restores part by part.
final class LayoutTests: XCTestCase {
    private var suiteName: String!

    override func setUp() {
        suiteName = "standard.tests.layout.\(UUID().uuidString)"
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    @MainActor
    private func makePreferences() throws -> PreferencesStore {
        PreferencesStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
    }

    @MainActor
    func testPreferencesKeepTheLayoutAndItsHistory() throws {
        let preferences = try makePreferences()
        XCTAssertEqual(preferences.layout, .default)
        var notifications = 0
        preferences.onLayoutChange = { notifications += 1 }

        var next = preferences.layout
        next.accent = .sage
        next.density = .compact
        let revision = try XCTUnwrap(preferences.applyLayoutChange(next, summary: "Change accent colour and spacing", requestedBy: "Claude"))
        XCTAssertEqual(preferences.accent, .sage)
        XCTAssertEqual(preferences.density, .compact)
        XCTAssertGreaterThan(notifications, 0, "The app re-shares the layout and refreshes the widgets")
        XCTAssertNil(preferences.applyLayoutChange(next, summary: "Again", requestedBy: "Claude"), "A change that changes nothing is not recorded")

        // Stored, so the next launch reads it back.
        let reopened = try makePreferences()
        XCTAssertEqual(reopened.layout, next)
        XCTAssertEqual(reopened.layoutHistory.revisions.map(\.id), [revision.id])

        // The user set the spacing back by hand: undo restores only the accent.
        preferences.density = .comfortable
        XCTAssertTrue(preferences.canUndoLayoutChange(revision.id))
        XCTAssertEqual(try preferences.undoLayoutChange(revision.id), [.accent])
        XCTAssertEqual(preferences.layout, .default)
        XCTAssertNotNil(preferences.layoutHistory.revision(revision.id)?.undoneAt)
        XCTAssertFalse(preferences.canUndoLayoutChange(revision.id))
        XCTAssertThrowsError(try preferences.undoLayoutChange(revision.id))

        preferences.reset()
        XCTAssertEqual(preferences.layout, .default)
        XCTAssertTrue(preferences.layoutHistory.isEmpty)
    }

    @MainActor
    func testClaudesProposalWaitsForTheUserAndIsSharedBack() async throws {
        let preferences = try makePreferences()
        preferences.claudePermissions.externalAccessEnabled = true
        let store = try DataStore.inMemory()
        let applier = ToolWriteApplier(store: store, calendarProvider: UnavailableCalendar(), preferences: preferences)
        let runner = ClaudeToolRunner(store: store, preferences: preferences, applier: applier, catalog: try ToolCatalog.bundled())
        func records() -> [BridgeRecord] {
            store.exporter.records(for: [.appearance],
                                   external: ExternalData(appLayout: preferences.layout, layoutHistory: preferences.layoutHistory),
                                   includeHealth: false)
        }

        let proposal = await runner.handle(toolUseID: "command-1", toolName: "update_app_layout",
                                           arguments: ["accent": "ocean", "tabs": ["planner", "habits", "health"]],
                                           clientName: "Claude") { records() }
        guard case .needsApproval(let change) = proposal else { return XCTFail("Look and layout changes must wait for the user") }
        XCTAssertEqual(change.summary, "Change accent colour and tab bar")
        XCTAssertEqual(change.detail, ["Accent colour: Champagne → Ocean", "Tab bar: Planner, Tasks, Journal → Planner, Habits, Health"])
        XCTAssertEqual(preferences.layout, .default, "Nothing changes before the user approves")

        let (result, isError) = runner.applyApproved(change)
        XCTAssertFalse(isError)
        XCTAssertEqual(result.objectValue?["status"]?.stringValue, "applied")
        XCTAssertEqual(preferences.accent, .ocean)
        XCTAssertEqual(preferences.tabConfiguration.primary, [.planner, .habits, .health])
        XCTAssertEqual(preferences.layoutHistory.revisions.map(\.requestedBy), ["Claude"])

        // Claude reads the new layout and the change it made.
        let read = await runner.handle(toolUseID: "command-2", toolName: "get_app_layout", arguments: [:], clientName: "Claude") {
            records()
        }
        guard case .result(let value, isError: false) = read else { return XCTFail("get_app_layout failed") }
        XCTAssertEqual(value.objectValue?["accent"]?.stringValue, "ocean")
        XCTAssertEqual(value.objectValue?["recentChanges"]?.arrayValue?.count, 1)

        // With "Look and layout" off, Claude can neither read nor propose.
        preferences.claudePermissions.setLevel(.off, for: .appearance)
        let denied = await runner.handle(toolUseID: "command-3", toolName: "update_app_layout", arguments: ["density": "compact"],
                                         clientName: "Claude") { records() }
        guard case .result(_, isError: true) = denied else { return XCTFail("The module is off") }
        XCTAssertEqual(preferences.density, .comfortable)
    }
}
