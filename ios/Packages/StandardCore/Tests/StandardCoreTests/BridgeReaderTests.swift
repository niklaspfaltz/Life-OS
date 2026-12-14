import Foundation
import Testing
@testable import StandardCore

private func berlinCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}

@Suite struct HashAndFormatTests {
    @Test func sha256MatchesKnownVectors() {
        #expect(SHA256Digest.hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(SHA256Digest.hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(SHA256Digest.hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")
            == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        #expect(SHA256Digest.hex(String(repeating: "a", count: 1000)).count == 64)
    }

    @Test func isoFormatUsesColonOffsets() {
        let date = Date(timeIntervalSince1970: 1_781_085_600) // 2026-06-10T10:00:00Z
        #expect(ISODate.format(date, timeZone: TimeZone(identifier: "Europe/Berlin")!) == "2026-06-10T12:00:00+02:00")
        #expect(ISODate.format(date, timeZone: TimeZone(identifier: "America/New_York")!) == "2026-06-10T06:00:00-04:00")
        #expect(ISODate.format(date, timeZone: TimeZone(identifier: "UTC")!) == "2026-06-10T10:00:00Z")
        #expect(ISODate.format(date, timeZone: TimeZone(identifier: "Asia/Kolkata")!) == "2026-06-10T15:30:00+05:30")
    }

    @Test func externalEventIDsAreStableShortAndPerOccurrence() {
        let start = Date(timeIntervalSince1970: 1_781_085_600)
        let a = BridgePayloadBuilder.externalEventID(eventIdentifier: "ABC:DEF", occurrenceStart: start)
        let b = BridgePayloadBuilder.externalEventID(eventIdentifier: "ABC:DEF", occurrenceStart: start.addingTimeInterval(86_400))
        #expect(a.hasPrefix("ek-") && a.count == 35)
        #expect(a == BridgePayloadBuilder.externalEventID(eventIdentifier: "ABC:DEF", occurrenceStart: start))
        #expect(a != b)
        #expect(a.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" })
    }
}

@Suite struct BridgeReaderParityTests {
    struct Fixture: Decodable {
        struct Call: Decodable {
            var tool: String
            var arguments: [String: JSONValue]
            var expected: JSONValue
        }
        var timeZone: String
        var now: String
        var records: [BridgeRecord]
        var calls: [Call]
    }

    /// The same fixture runs against backend/src/mcp/reads.ts (vitest), so both implementations agree.
    @Test func answersLikeTheServer() throws {
        let url = try #require(Bundle.module.url(forResource: "read-parity", withExtension: "json"))
        let fixture = try BridgeJSON.decoder().decode(Fixture.self, from: Data(contentsOf: url))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: fixture.timeZone))
        let now = try #require(ISODate.parse(fixture.now, calendar: calendar))
        let reader = BridgeReader(calendar: calendar, now: now, records: fixture.records)
        #expect(fixture.calls.count > 30)
        for call in fixture.calls {
            let actual: JSONValue
            do {
                actual = try reader.run(call.tool, arguments: call.arguments)
            } catch let error as BridgeReader.ReadError {
                actual = ["error": .string(error.message)]
            }
            #expect(actual == call.expected, "\(call.tool) \(call.arguments.keys.sorted())\nexpected: \(call.expected.jsonString())\nactual:   \(actual.jsonString())")
        }
    }

    @Test func coversEveryReadToolInTheCatalog() throws {
        let catalog = try ToolCatalog.bundled()
        let reads = Set(catalog.tools.filter { $0.access == .read }.map(\.name))
        #expect(reads == BridgeReader.toolNames)
        for name in reads { #expect(!BridgeReader.kinds(for: name).isEmpty) }
    }
}

@Suite struct BridgePayloadTests {
    @Test func builtRecordsAreReadableByTheReader() throws {
        let calendar = berlinCalendar()
        let builder = BridgePayloadBuilder(calendar: calendar)
        let now = date(2026, 6, 10, 12)
        let task = TaskSnapshot(title: "Pay rent", priority: .high, dueDate: date(2026, 6, 10), tags: ["home"], listName: "Inbox")
        let habit = HabitSnapshot(name: "Read", schedule: .weekdays([2, 4]), createdAt: date(2026, 1, 1), completionDays: [date(2026, 6, 8), date(2026, 6, 10)])
        let records = [
            builder.task(task, updatedAt: now),
            builder.habit(habit, category: "Mind", today: now, updatedAt: now),
        ]
        #expect(records[0].payload["dueDate"]?.stringValue == "2026-06-10T00:00:00+02:00")
        #expect(records[1].payload["schedule"] == ["type": "weekdays", "weekdays": [2, 4]])
        #expect(records[1].payload["isDoneToday"] == true)

        let reader = BridgeReader(calendar: calendar, now: now, records: records)
        let tasks = try reader.run("get_tasks", arguments: [:])
        #expect(tasks["total"] == 1)
        let habits = try reader.run("get_habits", arguments: [:])
        guard case .array(let list)? = habits["habits"], let first = list.first else {
            Issue.record("habits missing")
            return
        }
        #expect(first["completionDays"] == nil)
        #expect(first["name"] == "Read")
    }

    @Test func summariesDropSleepWithoutHealthAuthorisation() {
        let calendar = berlinCalendar()
        let builder = BridgePayloadBuilder(calendar: calendar)
        let summary = PeriodSummary(
            period: DateInterval(start: date(2026, 6, 8), end: date(2026, 6, 15)), tasksCompleted: 3, tasksCreated: 4,
            tasksOverdueAtEnd: 0, focusMinutes: 60, focusSessions: 2, focusMinutesByCategory: [:], habitCompletionRate: Metric(0.5),
            averageSleepHours: Metric(7.2), journalEntries: 1, activeGoals: 1, averageGoalProgress: nil,
            days: [DayActivity(day: date(2026, 6, 8), tasksCompleted: 1, focusMinutes: 30, habitsDone: 1, sleepHours: 7.25)],
            tasksCompletedChange: nil, focusMinutesChange: nil)
        let without = builder.periodSummary(summary, period: .week, includeHealth: false, updatedAt: date(2026, 6, 10))
        let with = builder.periodSummary(summary, period: .week, includeHealth: true, updatedAt: date(2026, 6, 10))
        #expect(without.id == "week:2026-06-08")
        #expect(without.payload["averageSleepHours"] == nil)
        #expect(!without.payload.jsonString().contains("sleepHours"))
        #expect(with.payload["averageSleepHours"]?["value"] == 7.2)
    }
}

@Suite struct ToolWriteParserTests {
    let calendar = berlinCalendar()

    func parse(_ tool: String, _ arguments: [String: JSONValue]) throws -> ToolWrite {
        try ToolWriteParser.parse(toolName: tool, arguments: arguments, calendar: calendar)
    }

    func failure(_ tool: String, _ arguments: [String: JSONValue]) -> String? {
        do {
            _ = try parse(tool, arguments)
            return nil
        } catch let error as ToolWriteError {
            return error.message
        } catch {
            return "\(error)"
        }
    }

    @Test func freeTimeRatingsFollowTheServerRules() throws {
        let ok = try parse("rate_free_time", ["ratings": [["activity": "  Gaming  night ", "rating": "unproductive", "reason": " Late  "]]])
        #expect(ok == .rateFreeTime([FreeTimeRatingDraft(activity: "Gaming night", rating: .unproductive, reason: "Late")]))
        #expect(failure("rate_free_time", [:]) == "ratings must list 1 to 30 activities.")
        #expect(failure("rate_free_time", ["ratings": [["activity": " ", "rating": "neutral"]]]) == "ratings[0].activity must have 1 to 60 characters.")
        #expect(failure("rate_free_time", ["ratings": [["activity": "Gaming", "rating": "bad"]]])
                == "ratings[0].rating must be productive, neutral or unproductive.")
        #expect(failure("rate_free_time", ["ratings": [["activity": "Gaming", "rating": "neutral", "reason": .string(String(repeating: "x", count: 201))]]])
                == "ratings[0].reason may be at most 200 characters.")
        #expect(failure("rate_free_time", ["ratings": [["activity": "Gaming", "rating": "neutral"], ["activity": "GAMING ", "rating": "productive"]]])
                == "“GAMING” is listed twice.")
    }

    @Test func freeTimeLogsFollowTheServerRules() throws {
        let day = try #require(DayMath.parseDayKey("2026-06-09", calendar: calendar))
        let ok = try parse("log_free_time", ["date": "2026-06-09", "activity": "  Board   games ", "minutes": 90])
        #expect(ok == .logFreeTime(FreeTimeLogDraft(day: day, activity: "Board games", minutes: 90)))
        #expect(ok.summary(calendar: calendar).hasPrefix("Log free time: Board games, 1 h 30 min on "))
        #expect(failure("log_free_time", ["activity": "Gaming", "minutes": 30]) == "date is required.")
        #expect(failure("log_free_time", ["date": "2026-6-9", "activity": "Gaming", "minutes": 30]) == "date must be a date like 2026-03-01.")
        #expect(failure("log_free_time", ["date": "2026-06-09", "activity": "  ", "minutes": 30]) == "activity must have 1 to 60 characters.")
        #expect(failure("log_free_time", ["date": "2026-06-09", "activity": .string(String(repeating: "x", count: 61)), "minutes": 30])
                == "activity must have 1 to 60 characters.")
        for minutes: JSONValue in [0, 1441, 1.5, "30"] {
            #expect(failure("log_free_time", ["date": "2026-06-09", "activity": "Gaming", "minutes": minutes])
                    == "minutes must be a whole number from 1 to 1440.")
        }
    }

    @Test func claudeLogsFreeTimeOnlyForTheLastWeek() throws {
        // 10 June 2026, noon in Berlin: today and the six days before.
        let now = try #require(ISO8601DateFormatter().date(from: "2026-06-10T12:00:00+02:00"))
        func check(_ key: String) -> String? {
            do {
                try FreeTimeLogDraft.checkDay(DayMath.parseDayKey(key, calendar: calendar)!, now: now, calendar: calendar)
                return nil
            } catch let error as ToolWriteError {
                return error.message
            } catch {
                return "\(error)"
            }
        }
        #expect(check("2026-06-10") == nil)
        #expect(check("2026-06-04") == nil)
        #expect(check("2026-06-03") == "date must be today or one of the 6 days before (2026-06-04 to 2026-06-10).")
        #expect(check("2026-06-11") == "date must be today or one of the 6 days before (2026-06-04 to 2026-06-10).")
    }

    @Test func tasksDistinguishAllDayAndTimedDueDates() throws {
        guard case .createTask(let allDay) = try parse("create_task", ["title": "Pay rent", "dueDate": "2026-06-12", "priority": "high"]) else {
            Issue.record("wrong case")
            return
        }
        #expect(allDay.dueHasTime == false)
        #expect(allDay.dueDate == date(2026, 6, 12))
        #expect(allDay.priority == .high)

        guard case .createTask(let timed) = try parse("create_task", ["title": "Call", "dueDate": "2026-06-12T15:30:00+02:00"]) else {
            Issue.record("wrong case")
            return
        }
        #expect(timed.dueHasTime)
        #expect(timed.dueDate == date(2026, 6, 12, 15, 30))

        guard case .updateTask(let cleared) = try parse("update_task", ["id": "x", "dueDate": .null]) else {
            Issue.record("wrong case")
            return
        }
        #expect(cleared.dueDate == .some(nil))
        guard case .updateTask(let untouched) = try parse("update_task", ["id": "x", "title": "New"]) else {
            Issue.record("wrong case")
            return
        }
        #expect(untouched.dueDate == nil)
        #expect(failure("create_task", ["title": "x", "dueDate": "next week"]) == "dueDate must be YYYY-MM-DD or an ISO 8601 date-time with offset.")
    }

    @Test func semanticChecksMatchTheServer() {
        #expect(failure("create_calendar_event", ["title": "x", "start": "2026-06-10T10:00:00+02:00", "end": "2026-06-10T09:00:00+02:00"])
            == "end must not be before start.")
        #expect(failure("create_calendar_event", ["title": "x", "start": "2026-06-10T10:00:00", "end": "2026-06-10T11:00:00+02:00"])
            == "start must be an ISO 8601 date-time with a time zone offset.")
        #expect(failure("create_habit", ["name": "Run", "schedule": ["type": "weekdays"]])
            == "schedule.weekdays is required when schedule.type is weekdays.")
        #expect(failure("add_collection_item", ["name": "Watch", "category": "Watches", "purchasePrice": 100])
            == "currency is required with purchasePrice.")
        #expect(failure("create_journal_entry", ["body": "x", "day": "2026-02-31"]) == "day must be a date like 2026-03-01.")
        #expect(failure("create_daily_plan", ["date": "2026-06-10", "blocks": [
            ["title": "A", "start": "2026-06-10T09:00:00+02:00", "end": "2026-06-10T10:00:00+02:00"],
            ["title": "B", "start": "2026-06-10T09:30:00+02:00", "end": "2026-06-10T11:00:00+02:00"],
        ]]) == "Plan blocks must not overlap.")
        #expect(failure("update_goal", ["id": "g", "progress": 1.5]) == "progress must be between 0 and 1.")
    }

    @Test func parsesPlansHabitsAndDeletions() throws {
        guard case .setDailyPlan(let plan) = try parse("update_daily_plan", ["date": "2026-06-10", "blocks": [
            ["title": "Deep work", "start": "2026-06-10T11:00:00+02:00", "end": "2026-06-10T12:00:00+02:00", "kind": "focus"],
            ["title": "Email", "start": "2026-06-10T09:00:00+02:00", "end": "2026-06-10T09:30:00+02:00"],
        ]]) else {
            Issue.record("wrong case")
            return
        }
        #expect(plan.replacesExisting)
        #expect(plan.blocks.map(\.title) == ["Email", "Deep work"])
        #expect(plan.blocks[1].kind == .focus)

        guard case .createHabit(let habit) = try parse("create_habit", ["name": "Stretch", "schedule": ["type": "timesPerWeek", "timesPerWeek": 3], "routine": "evening"]) else {
            Issue.record("wrong case")
            return
        }
        #expect(habit.schedule == .timesPerWeek(3))
        #expect(habit.routine == .evening)

        let deletion = try parse("request_deletion", ["entityType": "note", "id": "N1", "reason": "duplicate"])
        #expect(deletion.targetID == "N1")
        #expect(deletion.summary(calendar: calendar) == "Delete note — duplicate")
    }
}
