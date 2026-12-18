import Foundation
import Testing
@testable import StandardCore

@Suite struct JournalStyleTests {
    @Test func everyStyleIsEasyToRead() {
        for style in JournalStyle.allCases {
            for palette in [style.light, style.dark] {
                #expect(ColorContrast.ratio(palette.ink, palette.paper) >= 7, "\(style) ink")
                #expect(ColorContrast.ratio(palette.secondaryInk, palette.paper) >= 4.5, "\(style) secondary ink")
                #expect(palette.rule != palette.paper, "\(style) rule lines must be visible")
            }
        }
    }

    @Test func stylesHaveDistinctNamesAndTheOldSwitchMapsToOne() {
        #expect(Set(JournalStyle.allCases.map(\.title)).count == JournalStyle.allCases.count)
        #expect(JournalStyle.migrated(serif: true) == .classic)
        #expect(JournalStyle.migrated(serif: false) == .minimal)
        #expect(JournalStyle.notebook.isRuled && !JournalStyle.classic.isRuled)
    }
}

@Suite struct JournalScheduleTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    func at(_ hour: Int, _ minute: Int = 0, day: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour, minute: minute))!
    }

    @Test func momentsFollowTheTimeOfWriting() {
        #expect(JournalMoment.of(at(7), calendar: calendar) == .morning)
        #expect(JournalMoment.of(at(14, 59), calendar: calendar) == .morning)
        #expect(JournalMoment.of(at(15), calendar: calendar) == .evening)
        #expect(JournalMoment.of(at(23, 30), calendar: calendar) == .evening)
    }

    @Test func choicesAndTimes() {
        #expect(JournalSchedule.Moments.both.moments == [.morning, .evening])
        #expect(JournalSchedule.Moments.off.moments.isEmpty)
        let schedule = JournalSchedule(moments: .both, morningMinutes: 2 * 60, eveningMinutes: 24 * 60, reminders: true)
        #expect(schedule.morningMinutes == 4 * 60, "Clamped to the morning")
        #expect(schedule.eveningMinutes == 23 * 60 + 30, "Clamped to the evening")
        #expect(schedule.reminderTimes.map(\.moment) == [.morning, .evening])
        #expect(JournalSchedule(moments: .both).reminderTimes.isEmpty, "No reminders unless asked for")
    }

    @Test func eveningReflectionOpensOnceAfterTheEveningTime() {
        let schedule = JournalSchedule(moments: .evening, eveningMinutes: 21 * 60)
        #expect(!schedule.eveningReflectionIsDue(now: at(20, 59), shownDay: nil, entryTimesToday: [], calendar: calendar))
        #expect(schedule.eveningReflectionIsDue(now: at(21, 10), shownDay: nil, entryTimesToday: [], calendar: calendar))
        #expect(schedule.eveningReflectionIsDue(now: at(21, 10), shownDay: "2026-06-09", entryTimesToday: [at(8)], calendar: calendar),
                "A morning page does not count as the reflection")
        #expect(!schedule.eveningReflectionIsDue(now: at(21, 10), shownDay: "2026-06-10", entryTimesToday: [], calendar: calendar))
        #expect(!schedule.eveningReflectionIsDue(now: at(22), shownDay: nil, entryTimesToday: [at(19)], calendar: calendar))
        #expect(!JournalSchedule(moments: .morning).eveningReflectionIsDue(now: at(22), shownDay: nil, entryTimesToday: [], calendar: calendar))
        var quiet = schedule
        quiet.opensEveningReflection = false
        #expect(!quiet.eveningReflectionIsDue(now: at(22), shownDay: nil, entryTimesToday: [], calendar: calendar))
    }

    @Test func decodingIsTolerantAndOldRemindersCarryOver() throws {
        let decoded = try JSONDecoder().decode(JournalSchedule.self, from: Data(#"{"moments":"sometimes","eveningMinutes":1260}"#.utf8))
        #expect(decoded.moments == .evening)
        #expect(decoded.eveningMinutes == 21 * 60)
        let migrated = JournalSchedule.migrated(eveningReminderMinutes: 20 * 60 + 30)
        #expect(migrated.reminders && migrated.eveningMinutes == 20 * 60 + 30 && migrated.moments == .evening)
        #expect(JournalSchedule.migrated(eveningReminderMinutes: nil) == JournalSchedule())
    }

    @Test func morningAndEveningPromptsDiffer() {
        let morning = JournalPrompts.prompt(for: at(8), moment: .morning, calendar: calendar)
        #expect(JournalPrompts.morning.contains(morning))
        #expect(JournalPrompts.evening.contains(JournalPrompts.prompt(for: at(8), moment: .evening, calendar: calendar)))
        #expect(Set(JournalPrompts.morning).isDisjoint(with: JournalPrompts.evening))
    }
}

@Suite struct EveningReviewTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    func at(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: hour, minute: minute))!
    }

    @Test func reviewListsThePlanHabitsAndFreeTime() {
        let taskID = UUID()
        let doneTaskID = UUID()
        let blocks = [
            PlannedBlock(title: "Go for a run", interval: DateInterval(start: at(18), end: at(18, 30)), kind: .personal),
            PlannedBlock(title: "Tax return", interval: DateInterval(start: at(7), end: at(8)), kind: .task, taskID: taskID),
            PlannedBlock(title: "Coffee", interval: DateInterval(start: at(10), end: at(10, 15)), kind: .break),
            PlannedBlock(title: "Invoice", interval: DateInterval(start: at(8), end: at(8, 30)), kind: .task, taskID: doneTaskID),
        ]
        let tasks = [TaskSnapshot(id: taskID, title: "Tax return"), TaskSnapshot(id: doneTaskID, title: "Invoice", isCompleted: true)]
        let habits = [HabitSnapshot(name: "Read", createdAt: at(1)), HabitSnapshot(name: "Old", createdAt: at(1), isArchived: true)]
        let work = AgendaEvent(id: "w", title: "Arbeit", start: at(9), end: at(17), source: .apple)
        var profile = PlanningProfile()
        profile.notePlanned("walk")
        profile.markNotInterested("run")

        let review = EveningReview.build(day: at(21), events: [work], plannedBlocks: blocks, tasks: tasks, habits: habits,
                                         profile: profile, calendar: calendar)
        #expect(review.plan.map(\.title) == ["Tax return", "Invoice", "Go for a run"], "In time order, breaks left out")
        #expect(review.plan.map(\.isDone) == [false, true, false])
        #expect(review.habits.map(\.name) == ["Read"])
        #expect(review.kind == .workday)
        // 07:00–22:00 minus 07:00–08:30, 09:00–17:00 and 18:00–18:30: 08:30–09:00, 17:00–18:00, 18:30–22:00.
        #expect(review.freeMinutes == 30 + 60 + 210)
        #expect(review.ideas.first?.id == "walk", "Often planned ideas first")
        #expect(!review.ideas.contains { $0.id == "run" }, "Never an idea the user turned down")
        #expect(review.ideas.count == EveningReview.maxIdeas)
    }

    @Test func answersBecomeTheEntryAndTheChanges() {
        let taskID = UUID()
        let run = EveningReview.PlanItem(id: UUID(), title: "Go for a run", interval: DateInterval(start: at(18), end: at(18, 30)),
                                         kind: .personal, taskID: nil, isDone: false)
        let tax = EveningReview.PlanItem(id: UUID(), title: "Tax return", interval: DateInterval(start: at(7), end: at(8)),
                                         kind: .task, taskID: taskID, isDone: false)
        let read = EveningReview.HabitItem(id: UUID(), name: "Read", isDone: false)
        let review = EveningReview(day: at(0), plan: [tax, run], habits: [read], freeTime: [], kind: .workday, ideas: [])

        var rating = EveningReviewAnswers()
        rating.productivity = 4
        #expect(!rating.isEmpty)
        #expect(EveningReviewComposer.body(review, rating).contains("4/5"))

        var answers = EveningReviewAnswers(done: [tax.id], notDone: [run.id], habitsDone: [read.id], highlight: "  A long talk with Mia. ")
        #expect(!answers.isEmpty)
        answers.addFreeTime("Take a walk", minutes: 45)
        answers.addFreeTime("take a WALK", minutes: 10)
        answers.addFreeTime("   ")
        answers.addFreeTime("Board games", minutes: 90)
        #expect(answers.freeTime == ["Take a walk", "Board games"])
        #expect(answers.freeTimeMinutes(for: "TAKE A WALK") == 45, "The second spelling changes nothing")

        #expect(EveningReviewComposer.body(review, answers)
                == "A long talk with Mia.\n\nFree time: Take a walk (45 min), Board games (1 h 30 min).\nDone: Tax return, Read.\nNot done: Go for a run.")
        #expect(EveningReviewComposer.tasksToComplete(review, answers) == [taskID])
        #expect(EveningReviewComposer.habitsToCheck(review, answers) == [read.id])
        #expect(EveningReviewComposer.ideasDone(answers, profile: PlanningProfile()) == ["walk"])

        answers.removeFreeTime("board GAMES")
        #expect(answers.freeTime == ["Take a walk"])
        #expect(EveningReviewAnswers().isEmpty)
        #expect(EveningReviewComposer.body(review, EveningReviewAnswers()) == "")
    }
}
