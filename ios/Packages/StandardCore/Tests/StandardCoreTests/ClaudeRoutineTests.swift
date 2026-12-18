import Foundation
import Testing
@testable import StandardCore

@Suite struct ClaudeRoutineTests {
    let zurich = TimeZone(identifier: "Europe/Zurich")!

    @Test func defaultsPlanTheMorningAndRateTheEvening() {
        let routine = ClaudeRoutine()
        #expect(routine.morningMinutes == 7 * 60)
        #expect(routine.eveningMinutes == 21 * 60 + 30)
        #expect(routine.steps(in: .morning) == [.planToday, .draftReplies])
        #expect(routine.steps(in: .evening) == [.rateFreeTime])
        #expect(routine.runs == [.morning, .evening])
        #expect(routine.copiedMessage == nil)
    }

    @Test func stepsStayInTheirRunsAndTimesInTheirRanges() {
        var routine = ClaudeRoutine(morningMinutes: 60, eveningMinutes: 24 * 60, morning: [.planToday, .rateFreeTime, .planTomorrow],
                                    evening: [.planToday, .draftReplies])
        #expect(routine.morningMinutes == ClaudeRoutine.morningRange.lowerBound)
        #expect(routine.eveningMinutes == ClaudeRoutine.eveningRange.upperBound)
        #expect(routine.steps(in: .morning) == [.planToday])
        #expect(routine.steps(in: .evening) == [.draftReplies])

        routine.set(.planTomorrow, in: .morning, on: true)
        #expect(!routine.contains(.planTomorrow, in: .morning))
        routine.set(.planTomorrow, in: .evening, on: true)
        routine.set(.draftReplies, in: .evening, on: false)
        #expect(routine.steps(in: .evening) == [.planTomorrow])
        routine.setMinutes(13 * 60, for: .morning)
        routine.setMinutes(18 * 60 + 15, for: .evening)
        #expect(routine.morningMinutes == 12 * 60)
        #expect(routine.eveningMinutes == 18 * 60 + 15)
        for step in ClaudeRoutine.Step.allCases { routine.set(step, in: .morning, on: false) }
        #expect(routine.runs == [.evening])
    }

    @Test func theMessageAsksForOneTaskPerRunWithItsInstructions() throws {
        let routine = ClaudeRoutine()
        let message = try #require(routine.setupMessage(timeZone: zurich))
        #expect(message.contains("“Life OS morning”, every day at 07:00"))
        #expect(message.contains("“Life OS evening”, every day at 21:30"))
        #expect(message.contains("Europe/Zurich"))
        #expect(message.contains(routine.instructions(for: .morning)))
        #expect(message.contains(routine.instructions(for: .evening)))

        var eveningOnly = routine
        eveningOnly.morning = []
        let single = try #require(eveningOnly.setupMessage(timeZone: zurich))
        #expect(single.hasPrefix("Please set up a scheduled task for me."))
        #expect(!single.contains("Life OS morning"))

        eveningOnly.evening = []
        #expect(eveningOnly.setupMessage(timeZone: zurich) == nil)
    }

    @Test func instructionsNameOnlyTheChosenStepsAndTheirLimits() {
        let routine = ClaudeRoutine(morning: [.planToday], evening: [.draftReplies, .rateFreeTime, .planTomorrow])
        let morning = routine.instructions(for: .morning)
        #expect(morning.contains("create_daily_plan"))
        #expect(morning.contains("get_day_context for today"))
        #expect(!morning.contains("draft_email"))
        #expect(!morning.contains("rate_free_time"))
        let evening = routine.instructions(for: .evening)
        #expect(evening.contains("days 2"))
        #expect(evening.contains("get_focus_history"))
        #expect(evening.contains("focusedSeconds"))
        #expect(!morning.contains("get_focus_history"))
        #expect(evening.contains("1. Draft replies"))
        #expect(evening.contains("2. Rate my free time"))
        #expect(evening.contains("3. Plan tomorrow"))
        #expect(evening.contains("at most \(ClaudeRoutine.draftsPerRun) drafts"))
        for text in [morning, evening] {
            #expect(text.contains("do not ask me anything"))
            #expect(text.contains("Never delete anything"))
            #expect(text.contains("never change Apple Calendar entries"))
        }
    }

    @Test func everyToolTheInstructionsNameExists() throws {
        let catalog = try ToolCatalog.bundled()
        let names = Set(catalog.tools.map(\.name))
        let everything = ClaudeRoutine(morning: Set(ClaudeRoutine.Step.allCases), evening: Set(ClaudeRoutine.Step.allCases))
        let text = everything.instructions(for: .morning) + everything.instructions(for: .evening)
        let named = text.split(whereSeparator: { !($0.isLetter || $0 == "_") }).map(String.init).filter { $0.contains("_") }
        #expect(!named.isEmpty)
        for name in named { #expect(names.contains(name), "\(name) is not a Life OS tool") }
        // And every step's tools belong to the modules the step asks for.
        for step in ClaudeRoutine.Step.allCases {
            let stepText = ClaudeRoutine.instruction(step)
            let tools = stepText.split(whereSeparator: { !($0.isLetter || $0 == "_") }).map(String.init).filter(names.contains)
            let writes = tools.compactMap { catalog.tool(named: $0) }.filter { $0.access != .read }
            #expect(!writes.isEmpty)
            for tool in writes { #expect(tool.module.map(step.modules.contains) ?? false, "\(tool.name) in \(step)") }
        }
    }

    @Test func stepsTellWhichAccessIsMissing() {
        let routine = ClaudeRoutine()
        var permissions = ClaudePermissions.default
        #expect(routine.missingAccess(for: .draftReplies, permissions: permissions) == [.mail])
        #expect(routine.missingAccess(for: .planToday, permissions: permissions).isEmpty)
        permissions.setLevel(.readOnly, for: .planner)
        permissions.setLevel(.readWrite, for: .mail)
        #expect(routine.missingAccess(for: .planToday, permissions: permissions) == [.planner])
        #expect(routine.missingAccess(for: .draftReplies, permissions: permissions).isEmpty)
    }

    @Test func aCopiedMessageGoesStaleWhenSettingsOrTheTimeZoneChange() throws {
        var routine = ClaudeRoutine()
        #expect(!routine.copiedMessageIsCurrent(timeZone: zurich))
        routine.copiedMessage = routine.setupMessage(timeZone: zurich)
        #expect(routine.copiedMessageIsCurrent(timeZone: zurich))
        #expect(!routine.copiedMessageIsCurrent(timeZone: try #require(TimeZone(identifier: "America/New_York"))))
        routine.setMinutes(8 * 60, for: .morning)
        #expect(!routine.copiedMessageIsCurrent(timeZone: zurich))
    }

    @Test func savedSettingsRoundTripAndOldOrNewOnesStillLoad() throws {
        var routine = ClaudeRoutine(morningMinutes: 6 * 60 + 45, evening: [.planTomorrow, .draftReplies])
        routine.copiedMessage = "hello"
        routine.copiedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let data = try JSONEncoder().encode(routine)
        #expect(try JSONDecoder().decode(ClaudeRoutine.self, from: data) == routine)

        let partial = Data(#"{"morning":["planToday","somethingNew"],"eveningMinutes":5000}"#.utf8)
        let loaded = try JSONDecoder().decode(ClaudeRoutine.self, from: partial)
        #expect(loaded.steps(in: .morning) == [.planToday])
        #expect(loaded.steps(in: .evening) == ClaudeRoutine().steps(in: .evening))
        #expect(loaded.eveningMinutes == ClaudeRoutine.eveningRange.upperBound)
        #expect(loaded.morningMinutes == ClaudeRoutine().morningMinutes)
        #expect(try JSONDecoder().decode(ClaudeRoutine.self, from: Data("{}".utf8)) == ClaudeRoutine())
    }

    @Test func onlyAnExplicitLinkIdentifiesTheTaskInFocusHistory() {
        let task = UUID()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let session = FocusSessionSnapshot(startedAt: start, endedAt: start.addingTimeInterval(900), focusedSeconds: 800)
        let builder = BridgePayloadBuilder(calendar: testCalendar)
        #expect(builder.focusSession(session).payload["taskId"] == nil)
        #expect(builder.focusSession(session, taskID: task).payload["taskId"] == .string(task.uuidString))
    }
}
