import Foundation
import Testing
@testable import StandardCore

@Suite struct FoundationTests {
    @Test func entityRefRoundTrip() throws {
        let id = UUID()
        let ref = EntityRef(kind: .journalEntry, id: id)
        #expect(ref.stringValue == "journal_entry:\(id.uuidString)")
        #expect(EntityRef(string: ref.stringValue) == ref)
        #expect(EntityRef(string: "nonsense") == nil)
        #expect(EntityRef(string: "task:not-a-uuid") == nil)
        #expect(EntityRef.parseList([ref.stringValue, "x:y"]) == [ref])
        let data = try JSONEncoder().encode([ref])
        #expect(try JSONDecoder().decode([EntityRef].self, from: data) == [ref])
    }

    @Test func dayKeysAndClockTimes() {
        #expect(DayMath.dayKey(date(2026, 3, 9, 23, 59), calendar: testCalendar) == "2026-03-09")
        #expect(DayMath.parseDayKey("2026-03-09", calendar: testCalendar) == date(2026, 3, 9))
        #expect(DayMath.parseDayKey("2026-02-31", calendar: testCalendar) == nil)
        #expect(DayMath.parseDayKey("2026-3", calendar: testCalendar) == nil)
        #expect(DayMath.parseClockTime("08:30") == 510)
        #expect(DayMath.parseClockTime("24:00") == nil)
        #expect(DayMath.daysBetween(date(2026, 3, 28, 23), date(2026, 3, 30, 1), calendar: testCalendar) == 2)
    }

    @Test func isoDates() {
        #expect(ISODate.parse("2026-06-10T09:00:00+02:00", calendar: testCalendar) == date(2026, 6, 10, 9))
        #expect(ISODate.parse("2026-06-10T07:00:00.000Z", calendar: testCalendar) == date(2026, 6, 10, 9))
        #expect(ISODate.parse("2026-06-10", calendar: testCalendar) == date(2026, 6, 10))
        #expect(ISODate.parse("yesterday", calendar: testCalendar) == nil)
    }

    @Test func textSearchAndExcerpts() {
        #expect(TextSearch.matches("zurich", fields: ["Trip to Zürich"]))
        #expect(!TextSearch.matches("geneva", fields: ["Trip to Zürich", nil]))
        let excerpt = TextSearch.excerpt(of: String(repeating: "a ", count: 100) + "needle here " + String(repeating: "b ", count: 100), around: "needle", radius: 10)
        #expect(excerpt.contains("needle"))
        #expect(excerpt.hasPrefix("…"))
        #expect(excerpt.hasSuffix("…"))
    }

    @Test func jsonValueRoundTrip() {
        let value: JSONValue = ["a": 1, "b": [true, nil, "x"], "c": 1.5]
        #expect(JSONValue.parse(value.jsonString()) == value)
        #expect(value["a"]?.intValue == 1)
        #expect(value["c"]?.intValue == nil)
    }
}

@Suite struct DashboardTests {
    @Test func layoutDecodingIgnoresUnknownSectionsAndAddsMissingOnes() throws {
        let json = #"{"order":["tasks","futureSection","agenda","tasks"],"hidden":["sleep","alsoUnknown"]}"#
        let layout = try JSONDecoder().decode(DashboardLayout.self, from: Data(json.utf8))
        #expect(layout.order.first == .tasks)
        #expect(layout.order.firstIndex(of: .tasks)! < layout.order.firstIndex(of: .agenda)!)
        #expect(layout.order.count == DashboardSection.allCases.count)
        #expect(layout.hidden == [.sleep])
        #expect(!layout.visibleSections.contains(.sleep))
    }

    @Test func cardsAddedByAnUpdateFollowTheirDefaultNeighbour() throws {
        // A layout saved before "Ideas for today" existed.
        let saved = #"{"order":["tasks","agenda","todayOverview","quickActions","habits","myModules","dailyProgress","sleep","focus","goals","journalPrompt"],"hidden":["sleep"]}"#
        let layout = try JSONDecoder().decode(DashboardLayout.self, from: Data(saved.utf8))
        #expect(layout.order == [.tasks, .replies, .agenda, .dayIdeas, .todayOverview, .quickActions, .habits, .myModules, .dailyProgress,
                                 .sleep, .focus, .goals, .journalPrompt])
        #expect(layout.isVisible(.dayIdeas) && !layout.isVisible(.sleep))
    }

    @Test func moveAndVisibility() {
        var layout = DashboardLayout(order: [.agenda, .tasks, .habits] + DashboardSection.allCases, hidden: [])
        layout.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(Array(layout.order.prefix(3)) == [.tasks, .habits, .agenda])
        layout.setVisible(.tasks, false)
        #expect(!layout.isVisible(.tasks))
        layout.reset()
        #expect(layout == .default)
    }

    @Test func tabConfigurationFillsSlotsAndExcludesHome() {
        let config = TabConfiguration(primary: [.home, .focus, .focus, .settings])
        #expect(config.primary == [.focus, .planner, .tasks])
        #expect(!config.moreModules.contains(.home))
        #expect(config.moreModules.contains(.journal))
        #expect(!config.moreModules.contains(.focus))
    }

    @Test func tabConfigurationDecodingSkipsRemovedModules() throws {
        let saved = Data(#"{"primary":["assistant","habits","habits","tasks"]}"#.utf8)
        let config = try JSONDecoder().decode(TabConfiguration.self, from: saved)
        #expect(config.primary == [.habits, .tasks, .planner])
        let roundTrip = try JSONDecoder().decode(TabConfiguration.self, from: JSONEncoder().encode(config))
        #expect(roundTrip == config)
    }

    @Test func greetings() {
        #expect(GreetingPeriod(date: date(2026, 6, 10, 7), calendar: testCalendar) == .morning)
        #expect(GreetingPeriod(date: date(2026, 6, 10, 23), calendar: testCalendar) == .night)
        #expect(GreetingPeriod.evening.greeting(name: "Niko") == "Good evening, Niko")
        #expect(GreetingPeriod.afternoon.greeting(name: "  ") == "Good afternoon")
    }
}

@Suite struct WidgetTests {
    let now = date(2026, 6, 10, 12)

    func snapshot() -> WidgetSnapshot {
        let taskID = UUID(), habitID = UUID()
        return WidgetSnapshot(
            generatedAt: now,
            events: [
                .init(id: "1", title: "Past", start: date(2026, 6, 10, 8), end: date(2026, 6, 10, 9), isAllDay: false),
                .init(id: "2", title: "Lunch", start: date(2026, 6, 10, 12, 30), end: date(2026, 6, 10, 13), isAllDay: false),
                .init(id: "3", title: "Holiday", start: date(2026, 6, 10), end: date(2026, 6, 11), isAllDay: true),
            ],
            tasks: [.init(id: taskID, title: "Call", dueDate: nil, priority: .none, isCompleted: false, isOverdue: false)],
            tasksRemainingToday: 1, tasksCompletedToday: 1,
            habits: [.init(id: habitID, name: "Read", symbol: "book", colorHex: nil, isDoneToday: false, streak: 4)]
        )
    }

    @Test func nextEventAndProgress() {
        let s = snapshot()
        #expect(s.nextEvent(after: now)?.title == "Lunch")
        #expect(abs(s.dailyProgress - 1.0 / 3.0) < 0.0001)
    }

    @Test func optimisticActions() {
        let s = snapshot()
        let taskID = s.tasks[0].id, habitID = s.habits[0].id
        let afterTask = s.applying(WidgetIntentAction(kind: .completeTask(taskID), createdAt: now, day: now), now: now)
        #expect(afterTask.tasks[0].isCompleted)
        #expect(afterTask.tasksRemainingToday == 0)
        #expect(afterTask.tasksCompletedToday == 2)
        let afterHabit = afterTask.applying(WidgetIntentAction(kind: .toggleHabit(habitID), createdAt: now, day: now), now: now)
        #expect(afterHabit.habits[0].isDoneToday)
        #expect(afterHabit.habits[0].streak == 5)
        #expect(afterHabit.dailyProgress == 1)
        let focus = afterHabit.applying(WidgetIntentAction(kind: .startFocus(minutes: 25), createdAt: now, day: now), now: now)
        #expect(focus.focus?.status == .running)
        #expect(focus.focus?.remaining(now: now) == TimeInterval(25 * 60))
    }

    @Test func queueDeduplicatesAndCancelsToggles() {
        let habit = UUID(), task = UUID()
        var queue = WidgetActionQueue()
        queue.enqueue(WidgetIntentAction(kind: .toggleHabit(habit), createdAt: now, day: date(2026, 6, 10)))
        queue.enqueue(WidgetIntentAction(kind: .completeTask(task), createdAt: now.addingTimeInterval(1), day: date(2026, 6, 10)))
        queue.enqueue(WidgetIntentAction(kind: .completeTask(task), createdAt: now.addingTimeInterval(2), day: date(2026, 6, 10)))
        queue.enqueue(WidgetIntentAction(kind: .toggleHabit(habit), createdAt: now.addingTimeInterval(3), day: date(2026, 6, 10)))
        let drained = queue.drain()
        #expect(drained.map(\.kind) == [.completeTask(task)])
        #expect(queue.actions.isEmpty)
    }

    @Test func snapshotCodableRoundTrip() throws {
        var s = snapshot()
        var focus = FocusTimerState(configuration: .pomodoro)
        focus.start(now: now)
        s.focus = focus
        s.sleep = .init(lastNightSeconds: 27_000, weekAverageSeconds: nil, bedtime: nil, wakeTime: nil)
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(WidgetSnapshot.self, from: data) == s)
    }
}

@Suite struct JournalKnowledgeTests {
    @Test func writingStreakAndMood() {
        let today = date(2026, 6, 10, 21)
        let days = [date(2026, 6, 7), date(2026, 6, 8, 22), date(2026, 6, 9)]
        #expect(JournalStatistics.writingStreak(entryDays: days, today: today, calendar: testCalendar) == 3)
        #expect(JournalStatistics.writingStreak(entryDays: days + [today], today: today, calendar: testCalendar) == 4)
        #expect(JournalStatistics.writingStreak(entryDays: [date(2026, 6, 1)], today: today, calendar: testCalendar) == 0)
        let entries = [JournalEntrySnapshot(day: today, mood: .great), JournalEntrySnapshot(day: today, mood: .neutral), JournalEntrySnapshot(day: today)]
        #expect(JournalStatistics.averageMood(entries) == 4)
    }

    @Test func journalSearch() {
        let entries = [
            JournalEntrySnapshot(day: date(2026, 6, 1), title: "Hike", body: "Climbed the Säntis", tags: ["Outdoors"]),
            JournalEntrySnapshot(day: date(2026, 6, 5), body: "Quiet day", mood: .neutral),
            JournalEntrySnapshot(day: date(2026, 6, 9), body: "Another hike in the rain", tags: ["outdoors"]),
        ]
        #expect(JournalSearch(text: "santis").apply(entries, calendar: testCalendar).count == 1)
        #expect(JournalSearch(tag: "OUTDOORS").apply(entries, calendar: testCalendar).map(\.day) == [date(2026, 6, 9), date(2026, 6, 1)])
        #expect(JournalSearch(from: date(2026, 6, 2), to: date(2026, 6, 5, 23)).apply(entries, calendar: testCalendar).count == 1)
        #expect(JournalSearch(mood: .neutral).apply(entries, calendar: testCalendar).count == 1)
        #expect(JournalEntrySnapshot(day: Date(), body: "one two\nthree").wordCount == 3)
    }

    @Test func wikiLinksAndBacklinks() {
        let a = KnowledgeNoteSnapshot(title: "Stoicism", body: "See [[Marcus Aurelius]] and [[Seneca|the younger]]. Again [[marcus aurelius]].")
        let b = KnowledgeNoteSnapshot(title: "Marcus Aurelius", body: "Meditations.")
        let c = KnowledgeNoteSnapshot(title: "Seneca", body: "Letters, cf. [[Stoicism]]")
        #expect(WikiLinkParser.linkedTitles(in: a.body) == ["Marcus Aurelius", "Seneca"])
        #expect(WikiLinkParser.resolveLinks(in: a.body, notes: [a, b, c]) == [b.id, c.id])
        #expect(WikiLinkParser.backlinks(to: a, in: [a, b, c]).map(\.id) == [c.id])
        #expect(WikiLinkParser.linkedTitles(in: "broken [[link") == [])
    }
}

@Suite struct JournalPromptTests {
    @Test func promptIsStablePerDayAndRotates() {
        let morning = JournalPrompts.prompt(for: date(2026, 6, 10, 7), calendar: testCalendar)
        let evening = JournalPrompts.prompt(for: date(2026, 6, 10, 23, 30), calendar: testCalendar)
        let nextDay = JournalPrompts.prompt(for: date(2026, 6, 11, 7), calendar: testCalendar)
        #expect(morning == evening)
        #expect(morning != nextDay)
        // Works for days before the reference date too (no negative index).
        #expect(JournalPrompts.all.contains(JournalPrompts.prompt(for: date(2020, 1, 1), calendar: testCalendar)))
        // Every prompt appears once per cycle.
        let cycle = (0..<JournalPrompts.all.count).map {
            JournalPrompts.prompt(for: DayMath.addDays($0, to: date(2026, 1, 1), calendar: testCalendar), calendar: testCalendar)
        }
        #expect(Set(cycle).count == JournalPrompts.all.count)
    }

    @Test func draftsHavePublicMemberwiseInitializers() {
        let draft = TaskDraft(title: "Book train", dueHasTime: false, priority: .high)
        #expect(draft.tags.isEmpty && draft.dueDate == nil)
        let patch = TaskPatch(id: "x", dueDate: .some(nil))
        #expect(patch.dueDate == .some(nil))
    }
}
