import Foundation
import Testing
@testable import StandardCore

@Suite struct FeatureRemindersTests {
    @Test func missingFieldsDecodeAsOff() throws {
        let decoder = JSONDecoder()
        let empty = try decoder.decode(FeatureReminders.self, from: Data("{}".utf8))
        #expect(empty.monthlyCleanUp == false)
        #expect(empty == FeatureReminders())

        // A value written by a newer build keeps what this build knows.
        let newer = try decoder.decode(FeatureReminders.self, from: Data(#"{"monthlyCleanUp":true,"fromANewerBuild":1}"#.utf8))
        #expect(newer.monthlyCleanUp)

        var on = FeatureReminders()
        on.monthlyCleanUp = true
        let roundTrip = try decoder.decode(FeatureReminders.self, from: JSONEncoder().encode(on))
        #expect(roundTrip == on)
    }
}

@Suite struct CleanUpTests {
    let now = date(2026, 12, 18, 12)

    func task(due: Date? = nil, done: Bool = false, updated: Date = date(2026, 12, 1)) -> CleanUpTaskInfo {
        CleanUpTaskInfo(id: UUID(), title: "Task", dueDate: due, isCompleted: done, updatedAt: updated)
    }

    func goal(created: Date = date(2026, 1, 1), deadline: Date? = nil, done: Bool = false, archived: Bool = false,
              activity: Date) -> CleanUpGoalInfo {
        CleanUpGoalInfo(id: UUID(), title: "Goal", createdAt: created, deadline: deadline, isCompleted: done,
                        isArchived: archived, lastActivity: activity)
    }

    func items(tasks: [CleanUpTaskInfo] = [], habits: [HabitSnapshot] = [], goals: [CleanUpGoalInfo] = [],
               kept: [String: Date] = [:], at moment: Date? = nil) -> [CleanUpItem] {
        CleanUp.items(tasks: tasks, habits: habits, goals: goals, kept: kept, now: moment ?? now, calendar: testCalendar)
    }

    @Test func listsTasksOverdueMoreThanThirtyDays() {
        let overdue = task(due: date(2026, 11, 17, 18))
        let recent = task(due: date(2026, 11, 18))
        let done = task(due: date(2026, 1, 1), done: true)
        let future = task(due: date(2027, 1, 1))
        let listed = items(tasks: [overdue, recent, done, future])
        #expect(listed.map(\.entityID) == [overdue.id])
        #expect(listed.first?.kind == .task)
        #expect(listed.first?.title == "Task")
        #expect(listed.first?.id == "task:\(overdue.id.uuidString)")
        #expect(listed.first?.reason == .overdue(since: date(2026, 11, 17)))
    }

    @Test func listsUndatedTasksUnchangedForSixtyDays() {
        let stale = task(updated: date(2026, 10, 19))
        let fresh = task(updated: date(2026, 10, 20))
        let listed = items(tasks: [stale, fresh])
        #expect(listed.map(\.entityID) == [stale.id])
        #expect(listed.first?.reason == .unchanged(since: date(2026, 10, 19)))
    }

    @Test func overdueCountsCalendarDaysAcrossDaylightSaving() {
        let due28February = task(due: date(2026, 2, 28))
        let due2March = task(due: date(2026, 3, 2))
        #expect(items(tasks: [due28February, due2March], at: date(2026, 4, 1, 9)).map(\.entityID) == [due28February.id])
        // The clocks went forward on 29 March: at 00:30 on 1 April a task due on 1 March is 31 calendar days
        // overdue, though fewer than 31 × 24 hours have passed.
        let due1March = task(due: date(2026, 3, 1))
        #expect(items(tasks: [due1March, due2March], at: date(2026, 4, 1, 0, 30)).map(\.entityID) == [due1March.id])
    }

    @Test func listsHabitsNotDoneForThirtyDays() {
        let created = date(2026, 9, 1)
        let lapsed = HabitSnapshot(name: "Read", createdAt: created, completionDays: [date(2026, 11, 18), date(2026, 10, 1)])
        let active = HabitSnapshot(name: "Walk", createdAt: created, completionDays: [date(2026, 11, 19)])
        let never = HabitSnapshot(name: "Stretch", createdAt: created)
        let young = HabitSnapshot(name: "Floss", createdAt: date(2026, 11, 25))
        let archived = HabitSnapshot(name: "Old", createdAt: created, isArchived: true)
        let listed = items(habits: [lapsed, active, never, young, archived])
        #expect(Set(listed.map(\.entityID)) == [lapsed.id, never.id])
        #expect(listed.allSatisfy { $0.kind == .habit })
        #expect(listed.first { $0.entityID == lapsed.id }?.reason == .notDone(since: date(2026, 11, 18)))
        #expect(listed.first { $0.entityID == lapsed.id }?.title == "Read")
        #expect(listed.first { $0.entityID == never.id }?.reason == .notDone(since: nil))
    }

    @Test func skipsHabitsNeverScheduledInTheWindow() {
        let unscheduled = HabitSnapshot(name: "Nothing", schedule: .weekdays([]), createdAt: date(2026, 9, 1))
        #expect(items(habits: [unscheduled]).isEmpty)
    }

    @Test func listsGoalsWithoutProgressForSixtyDays() {
        let stale = goal(activity: date(2026, 10, 19))
        let moving = goal(activity: date(2026, 10, 20))
        let done = goal(done: true, activity: date(2026, 1, 1))
        let archived = goal(archived: true, activity: date(2026, 1, 1))
        let young = goal(created: date(2026, 11, 1), activity: date(2026, 10, 19))
        let listed = items(goals: [stale, moving, done, archived, young])
        #expect(listed.map(\.entityID) == [stale.id])
        #expect(listed.first?.kind == .goal)
        #expect(listed.first?.reason == .noProgress(since: date(2026, 10, 19)))
    }

    @Test func listsGoalsMoreThanThirtyDaysPastTheirDeadline() {
        let yesterday = date(2026, 12, 17)
        let missed = goal(deadline: date(2026, 11, 17, 20), activity: yesterday)
        let recent = goal(deadline: date(2026, 11, 18), activity: yesterday)
        let listed = items(goals: [missed, recent])
        #expect(listed.map(\.entityID) == [missed.id])
        #expect(listed.first?.reason == .deadlinePassed(date(2026, 11, 17)))
        // A goal both past its deadline and without progress is listed once, for the deadline.
        let both = goal(deadline: date(2026, 6, 1), activity: date(2026, 1, 1))
        #expect(items(goals: [both]).map(\.reason) == [.deadlinePassed(date(2026, 6, 1))])
    }

    @Test func keptItemsStayHiddenForSixtyDays() throws {
        let stale = task(due: date(2026, 11, 1))
        let item = try #require(items(tasks: [stale]).first)
        let ended = "task:\(UUID().uuidString)"
        let running = "goal:\(UUID().uuidString)"
        let kept = CleanUp.keep(item, in: [ended: date(2026, 1, 1), running: date(2027, 1, 15)], now: now, calendar: testCalendar)
        #expect(kept[item.id] == DayMath.addDays(60, to: now, calendar: testCalendar))
        #expect(kept[ended] == nil)
        #expect(kept[running] == date(2027, 1, 15))
        #expect(items(tasks: [stale], kept: kept).isEmpty)
        #expect(items(tasks: [stale], kept: kept, at: DayMath.addDays(59, to: now, calendar: testCalendar)).isEmpty)
        #expect(items(tasks: [stale], kept: kept, at: DayMath.addDays(61, to: now, calendar: testCalendar)).map(\.entityID) == [stale.id])
    }

    @Test func ordersTasksThenHabitsThenGoalsOldestFirst() {
        let october = task(due: date(2026, 10, 1))
        let september = task(due: date(2026, 9, 1))
        // Oldest first by the reason's date; a habit never done counts from its creation.
        let doneInOctober = HabitSnapshot(name: "A", createdAt: date(2026, 1, 1), completionDays: [date(2026, 10, 1)])
        let neverDone = HabitSnapshot(name: "B", createdAt: date(2026, 11, 10))
        let doneInNovember = HabitSnapshot(name: "C", createdAt: date(2026, 2, 1), completionDays: [date(2026, 11, 15)])
        let idle = goal(activity: date(2026, 6, 1))
        let missed = goal(deadline: date(2026, 3, 1), activity: date(2026, 12, 1))
        let listed = items(tasks: [october, september], habits: [doneInNovember, neverDone, doneInOctober], goals: [idle, missed])
        #expect(listed.map(\.kind) == [.task, .task, .habit, .habit, .habit, .goal, .goal])
        #expect(listed.map(\.entityID) == [september.id, october.id, doneInOctober.id, neverDone.id, doneInNovember.id,
                                           missed.id, idle.id])
    }

    @Test func monthlyReminderIsOnTheFirstAtTen() {
        #expect(CleanUp.nextReminderDate(after: date(2026, 12, 18, 12), calendar: testCalendar) == date(2027, 1, 1, 10))
        #expect(CleanUp.nextReminderDate(after: date(2027, 1, 1, 9), calendar: testCalendar) == date(2027, 1, 1, 10))
        #expect(CleanUp.nextReminderDate(after: date(2027, 1, 1, 10), calendar: testCalendar) == date(2027, 2, 1, 10))
    }

    @Test func reminderBodyCountsItems() {
        #expect(CleanUp.reminderBody(count: 1) == "1 item looks stale.")
        #expect(CleanUp.reminderBody(count: 4) == "4 items look stale.")
    }
}
