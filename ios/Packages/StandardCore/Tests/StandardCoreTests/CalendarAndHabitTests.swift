import Foundation
import Testing
@testable import StandardCore

@Suite struct CalendarLayoutTests {
    func event(_ id: String, _ sh: Int, _ sm: Int, _ eh: Int, _ em: Int, allDay: Bool = false) -> AgendaEvent {
        AgendaEvent(id: id, title: id, start: date(2026, 6, 10, sh, sm), end: date(2026, 6, 10, eh, em), isAllDay: allDay, source: .standard)
    }

    @Test func overlappingEventsShareColumnsWithinCluster() {
        let events = [event("A", 9, 0, 10, 0), event("B", 9, 30, 10, 30), event("C", 10, 0, 11, 0), event("D", 12, 0, 13, 0)]
        let layout = EventColumnLayout.layout(events)
        #expect(layout["A"]?.column == 0)
        #expect(layout["B"]?.column == 1)
        #expect(layout["C"]?.column == 0) // reuses A's column
        #expect(layout["A"]?.columnCount == 2)
        #expect(layout["C"]?.columnCount == 2)
        #expect(layout["D"] == EventColumnLayout.Placement(eventID: "D", column: 0, columnCount: 1))
    }

    @Test func allDayEventsAreNotLaidOutOnTimeline() {
        #expect(EventColumnLayout.layout([event("Holiday", 0, 0, 0, 0, allDay: true)]).isEmpty)
    }

    @Test func monthGridStartsOnFirstWeekdayAndCoversFullWeeks() {
        let days = CalendarGrid.monthGridDays(for: date(2026, 6, 15), calendar: testCalendar)
        #expect(days.count % 7 == 0)
        #expect(days.first == date(2026, 6, 1)) // June 2026 starts on a Monday
        #expect(days.last == date(2026, 7, 5))
        #expect(CalendarGrid.weekDays(containing: date(2026, 6, 10), calendar: testCalendar).first == date(2026, 6, 8))
    }

    @Test func multiDayEventsAppearOnEveryDay() {
        let trip = AgendaEvent(id: "trip", title: "Trip", start: date(2026, 6, 10, 18), end: date(2026, 6, 12, 10), source: .apple)
        let grouped = CalendarGrid.groupByDay([trip], in: interval(date(2026, 6, 9), date(2026, 6, 14)), calendar: testCalendar)
        #expect(Set(grouped.keys) == [date(2026, 6, 10), date(2026, 6, 11), date(2026, 6, 12)])
        #expect(CalendarGrid.deduplicate([trip, trip]).count == 1)
    }
}

@Suite struct HabitTests {
    let today = date(2026, 6, 10, 20) // Wednesday

    @Test func dailyStreakToleratesOpenToday() {
        let habit = HabitSnapshot(name: "Read", createdAt: date(2026, 6, 1),
                                  completionDays: [date(2026, 6, 2), date(2026, 6, 3), date(2026, 6, 7), date(2026, 6, 8), date(2026, 6, 9)])
        let streak = HabitStreakCalculator.streak(for: habit, today: today, calendar: testCalendar)
        #expect(streak.current == 3)
        #expect(streak.longest == 3)
        #expect(streak.unit == .days)
    }

    @Test func weekdayHabitSkipsWeekends() {
        // Mon–Fri habit: Fri 5th done, weekend unscheduled, Mon 8th, Tue 9th, Wed 10th done.
        let habit = HabitSnapshot(name: "Run", schedule: .weekdays([2, 3, 4, 5, 6]), createdAt: date(2026, 6, 1),
                                  completionDays: [date(2026, 6, 4), date(2026, 6, 5), date(2026, 6, 8), date(2026, 6, 9), date(2026, 6, 10, 7)])
        #expect(HabitStreakCalculator.streak(for: habit, today: today, calendar: testCalendar).current == 5)
    }

    @Test func weeklyTargetStreakCountsWeeks() {
        // 3× per week. Week of Jun 1: 3 done. Week of Jun 8 (current): 1 so far → does not break.
        let habit = HabitSnapshot(name: "Gym", schedule: .timesPerWeek(3), createdAt: date(2026, 5, 25),
                                  completionDays: [date(2026, 5, 26), date(2026, 6, 1), date(2026, 6, 3), date(2026, 6, 5), date(2026, 6, 9)])
        let streak = HabitStreakCalculator.streak(for: habit, today: today, calendar: testCalendar)
        #expect(streak.unit == .weeks)
        #expect(streak.current == 1)
        #expect(!HabitStreakCalculator.isSatisfied(habit, on: today, calendar: testCalendar))
    }

    @Test func completionRateIgnoresDaysBeforeCreationAndDuplicateCompletions() {
        let habit = HabitSnapshot(name: "Meditate", createdAt: date(2026, 6, 8),
                                  completionDays: [date(2026, 6, 8, 7), date(2026, 6, 8, 21), date(2026, 6, 9)])
        let rate = HabitStreakCalculator.completionRate(for: habit, in: interval(date(2026, 6, 1), date(2026, 6, 11)), calendar: testCalendar)
        #expect(rate.map { abs($0 - 2.0 / 3.0) < 0.0001 } == true)
    }

    @Test func dayProgressCountsOnlyScheduledActiveHabits() {
        let a = HabitSnapshot(name: "A", createdAt: date(2026, 1, 1), completionDays: [date(2026, 6, 10)])
        let b = HabitSnapshot(name: "B", createdAt: date(2026, 1, 1))
        let weekend = HabitSnapshot(name: "Weekend", schedule: .weekdays([1, 7]), createdAt: date(2026, 1, 1))
        let archived = HabitSnapshot(name: "Old", createdAt: date(2026, 1, 1), isArchived: true)
        let progress = HabitDayProgress.compute(habits: [a, b, weekend, archived], day: today, calendar: testCalendar)
        #expect(progress == HabitDayProgress(due: 2, done: 1))
    }

    @Test func scheduleRawValueRoundTrip() {
        let schedule = HabitSchedule.weekdays([2, 4])
        #expect(HabitSchedule(rawValue: schedule.rawValue) == schedule)
        #expect(HabitSchedule(rawValue: "nonsense") == .daily)
        #expect(HabitSchedule.weekdays([2, 3, 4, 5, 6]).summary == "Weekdays")
        #expect(HabitSchedule.timesPerWeek(3).summary == "3× a week")
    }
}
