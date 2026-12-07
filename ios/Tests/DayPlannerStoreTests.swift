import Foundation
import XCTest
import StandardCore
import StandardData
import StandardIntegrations

/// The day planner on the device: the planning profile is kept, two weeks of free and busy
/// time go to Claude within its permissions, planned suggestions take their time, and
/// Claude's rules and ideas apply without overriding the user's own rules.
final class DayPlannerStoreTests: XCTestCase {
    private var suiteName: String!

    override func setUp() {
        suiteName = "standard.tests.planning.\(UUID().uuidString)"
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    @MainActor
    private func makePreferences() throws -> PreferencesStore {
        PreferencesStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
    }

    /// Wednesday, 10 June 2026, 08:00 in the calendar's time zone.
    private func morning(_ calendar: Calendar) throws -> Date {
        try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 8)))
    }

    @MainActor
    func testPreferencesKeepThePlanningProfile() throws {
        let preferences = try makePreferences()
        XCTAssertEqual(preferences.planning, PlanningProfile())
        var changes = 0
        preferences.onPlanningChange = { changes += 1 }

        let rule = try preferences.updatePlanning {
            try $0.setRule(match: .title, value: "Schicht", category: .work, origin: .user, now: Date())
        }
        XCTAssertEqual(changes, 1, "One change: one write, one sync, one refresh")
        preferences.updatePlanning { $0.suggestTasks = true }
        XCTAssertEqual(changes, 1, "A change that changes nothing is neither stored nor synced")
        preferences.updatePlanning { $0.markNotInterested("run") }
        preferences.morningPlannerShownDay = "2026-06-10"

        // Stored, so the next launch reads it back.
        let reopened = try makePreferences()
        XCTAssertEqual(reopened.planning.rules.map(\.id), [rule.id])
        XCTAssertEqual(reopened.planning.notInterested, ["run"])
        XCTAssertEqual(reopened.morningPlannerShownDay, "2026-06-10")

        preferences.reset()
        XCTAssertEqual(preferences.planning, PlanningProfile())
        XCTAssertNil(preferences.morningPlannerShownDay)
    }

    @MainActor
    func testTwoWeeksOfDayPlanningAreSharedWithinClaudesPermissions() throws {
        let store = try DataStore.inMemory()
        let calendar = store.exporter.calendar
        let now = try morning(calendar)
        let yesterday = DayMath.addDays(-1, to: calendar.startOfDay(for: now), calendar: calendar)
        let task = try store.tasks.create(TaskDraft(title: "Send the tax return", dueDate: yesterday, dueHasTime: false, priority: .high))
        let workStart = try XCTUnwrap(calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now))
        let workEnd = try XCTUnwrap(calendar.date(bySettingHour: 17, minute: 0, second: 0, of: now))
        let work = AgendaEvent(id: BridgePayloadBuilder.externalEventID(eventIdentifier: "work-1", occurrenceStart: workStart),
                               title: "Arbeit", start: workStart, end: workEnd, calendarName: "Kalender", source: .apple)
        let external = ExternalData(appleEvents: [work], planning: PlanningProfile())
        func records(_ modules: Set<AIModule>) -> [BridgeRecord] {
            store.exporter.records(for: modules, external: external, includeHealth: false, now: now)
        }
        func suggestions(_ day: [String: JSONValue]) -> [[String: JSONValue]] {
            (day["suggestions"]?.arrayValue ?? []).compactMap(\.objectValue)
        }

        // Calendar, tasks and planner allowed: titles, and the overdue task among the suggestions.
        let all = records([.planner, .calendar, .tasks])
        let days = all.filter { $0.kind == .dayContext }
        XCTAssertEqual(days.count, BridgePayloadBuilder.dayContextDays)
        XCTAssertEqual(days.first?.id, "2026-06-10")
        XCTAssertEqual(days.last?.id, "2026-06-23")
        XCTAssertEqual(all.filter { $0.kind == .planningProfile }.map(\.id), [BridgePayloadBuilder.planningProfileID])
        let today = try XCTUnwrap(days.first?.payload.objectValue)
        XCTAssertEqual(today["kind"]?.stringValue, "workday")
        let entry = try XCTUnwrap(today["entries"]?.arrayValue?.first?.objectValue)
        XCTAssertEqual(entry["title"]?.stringValue, "Arbeit")
        XCTAssertEqual(entry["category"]?.stringValue, "work")
        XCTAssertEqual(today["busy"]?.arrayValue?.count, 1, "Work blocks 09:00–17:00")
        XCTAssertTrue(suggestions(today).contains { $0["kind"]?.stringValue == "task" && $0["refId"]?.stringValue == task.id.uuidString },
                      "An overdue, important task fits into today's free time")
        let thirdDay = try XCTUnwrap(days.dropFirst(2).first?.payload.objectValue)
        XCTAssertNil(thirdDay["suggestions"], "Suggestions only for today and tomorrow")

        // Only the planner allowed: what entries mean, not what they are called, and no tasks.
        let limited = records([.planner])
        XCTAssertTrue(limited.allSatisfy { $0.module == .planner }, "No events or tasks leave the device")
        let limitedToday = try XCTUnwrap(limited.first { $0.kind == .dayContext }?.payload.objectValue)
        let limitedEntry = try XCTUnwrap(limitedToday["entries"]?.arrayValue?.first?.objectValue)
        XCTAssertNil(limitedEntry["title"], "Titles only with calendar access")
        XCTAssertEqual(limitedEntry["category"]?.stringValue, "work")
        XCTAssertFalse(suggestions(limitedToday).contains { $0["kind"]?.stringValue == "task" }, "Tasks only when Claude may read them")

        // Planning the task gives it its time in the plan, and it is not suggested again.
        let before = try XCTUnwrap(store.exporter.dayOutlook(from: now, days: 1, appleEvents: [work], profile: PlanningProfile(),
                                                             suggestionDays: 1, now: now).first)
        let suggestion = try XCTUnwrap(before.suggestions?.first(where: { $0.kind == .task }))
        try store.planner.addBlock(DayOutlookBuilder.block(for: suggestion), on: now)
        let after = try XCTUnwrap(store.exporter.dayOutlook(from: now, days: 1, appleEvents: [work], profile: PlanningProfile(),
                                                            suggestionDays: 1, now: now).first)
        XCTAssertFalse(after.suggestions?.contains(where: { $0.kind == .task }) ?? true)
        XCTAssertTrue(after.availability.busy.contains { $0.contains(suggestion.interval.start) })
        XCTAssertLessThan(after.availability.freeMinutes, before.availability.freeMinutes)
    }

    @MainActor
    func testClaudeAddsRulesAndIdeasButLeavesTheUsersRulesAlone() async throws {
        let preferences = try makePreferences()
        preferences.claudePermissions.externalAccessEnabled = true
        let store = try DataStore.inMemory()
        let applier = ToolWriteApplier(store: store, calendarProvider: UnavailableCalendar(), preferences: preferences)
        let runner = ClaudeToolRunner(store: store, preferences: preferences, applier: applier, catalog: try ToolCatalog.bundled())
        func records() -> [BridgeRecord] {
            store.exporter.records(for: [.planner], external: ExternalData(planning: preferences.planning), includeHealth: false)
        }

        let rule = await runner.handle(toolUseID: "command-1", toolName: "set_availability_rule",
                                       arguments: ["match": "calendar", "value": "Schulferien", "category": "vacation"],
                                       clientName: "Claude") { records() }
        guard case .result(let ruleResult, isError: false) = rule else { return XCTFail("The rule was not set") }
        XCTAssertEqual(ruleResult.objectValue?["status"]?.stringValue, "applied")
        XCTAssertEqual(preferences.planning.rules.map(\.value), ["Schulferien"])
        XCTAssertEqual(preferences.planning.rules.first?.origin, .claude)

        // The user decided what "Schicht" means: Claude cannot change it, whatever the spelling.
        try preferences.updatePlanning { try $0.setRule(match: .title, value: "Schicht", category: .work, origin: .user, now: Date()) }
        let override = await runner.handle(toolUseID: "command-2", toolName: "set_availability_rule",
                                           arguments: ["match": "title", "value": "SCHICHT", "category": "flexible"],
                                           clientName: "Claude") { records() }
        guard case .result(let refusal, isError: true) = override else { return XCTFail("Claude must not override the user's rule") }
        XCTAssertTrue(refusal.objectValue?["error"]?.stringValue?.contains("already decided") ?? false, "\(refusal)")
        XCTAssertEqual(preferences.planning.rules.first(where: { $0.value == "Schicht" })?.category, .work)

        let idea = await runner.handle(toolUseID: "command-3", toolName: "add_activity_idea",
                                       arguments: ["title": "Climbing gym", "minutes": 90, "category": "movement", "times": ["evening"]],
                                       clientName: "Claude") { records() }
        guard case .result(let ideaResult, isError: false) = idea else { return XCTFail("The idea was not added") }
        XCTAssertEqual(ideaResult.objectValue?["kind"]?.stringValue, "activity_idea")
        XCTAssertEqual(preferences.planning.customIdeas.map(\.title), ["Climbing gym"])
        XCTAssertEqual(preferences.planning.customIdeas.first?.origin, .claude)
        XCTAssertEqual(preferences.planning.customIdeas.first?.times, [.evening])

        // Claude reads the rules and ideas back with the days.
        let read = await runner.handle(toolUseID: "command-4", toolName: "get_day_context", arguments: ["days": 2],
                                       clientName: "Claude") { records() }
        guard case .result(let context, isError: false) = read else { return XCTFail("get_day_context failed") }
        XCTAssertEqual(context.objectValue?["days"]?.arrayValue?.count, 2)
        let profile = context.objectValue?["profile"]?.objectValue
        XCTAssertEqual(profile?["rules"]?.arrayValue?.count, 2)
        XCTAssertEqual(profile?["customIdeas"]?.arrayValue?.first?.objectValue?["title"]?.stringValue, "Climbing gym")

        // Every call is in the activity log, the refused one included.
        let logged = store.claude.recentLogs().map(\.toolName)
        XCTAssertEqual(logged.filter { $0 == "set_availability_rule" }.count, 2)
        XCTAssertTrue(logged.contains("add_activity_idea"))

        // With the planner read-only, Claude can read but not add.
        preferences.claudePermissions.setLevel(.readOnly, for: .planner)
        let denied = await runner.handle(toolUseID: "command-5", toolName: "add_activity_idea",
                                         arguments: ["title": "Sauna", "minutes": 60, "category": "rest"],
                                         clientName: "Claude") { records() }
        guard case .result(_, isError: true) = denied else { return XCTFail("The planner is read-only") }
        XCTAssertEqual(preferences.planning.customIdeas.count, 1)
    }
}
