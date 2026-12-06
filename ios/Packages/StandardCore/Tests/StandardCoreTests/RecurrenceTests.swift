import Foundation
import Testing
@testable import StandardCore

@Suite struct RecurrenceTests {
    @Test func dailyWithInterval() {
        let rule = RecurrenceRule(frequency: .daily, interval: 2)
        let start = date(2026, 3, 1, 9)
        let result = rule.occurrences(from: start, in: interval(date(2026, 3, 1), date(2026, 3, 8)), calendar: testCalendar)
        #expect(result == [date(2026, 3, 1, 9), date(2026, 3, 3, 9), date(2026, 3, 5, 9), date(2026, 3, 7, 9)])
    }

    @Test func weeklyOnSelectedWeekdays() {
        // Mon, Wed, Fri. 2026-03-04 is a Wednesday.
        let rule = RecurrenceRule(frequency: .weekly, weekdays: [2, 4, 6])
        let start = date(2026, 3, 4, 18, 30)
        let result = rule.occurrences(from: start, in: interval(date(2026, 3, 1), date(2026, 3, 14)), calendar: testCalendar)
        #expect(result == [date(2026, 3, 4, 18, 30), date(2026, 3, 6, 18, 30), date(2026, 3, 9, 18, 30),
                           date(2026, 3, 11, 18, 30), date(2026, 3, 13, 18, 30)])
    }

    @Test func weeklyKeepsLocalTimeAcrossDaylightSavingChange() {
        // Berlin switches to summer time on 2026-03-29.
        let rule = RecurrenceRule.weekly
        let start = date(2026, 3, 23, 9) // Monday
        let result = rule.occurrences(from: start, in: interval(date(2026, 3, 23), date(2026, 4, 7)), calendar: testCalendar)
        #expect(result.map { testCalendar.component(.hour, from: $0) } == [9, 9, 9])
    }

    @Test func monthlyOn31stSkipsShortMonths() {
        let rule = RecurrenceRule.monthly
        let start = date(2026, 1, 31, 8)
        let result = rule.occurrences(from: start, in: interval(date(2026, 1, 1), date(2026, 6, 1)), calendar: testCalendar)
        #expect(result == [date(2026, 1, 31, 8), date(2026, 3, 31, 8), date(2026, 5, 31, 8)])
    }

    @Test func yearlyOnLeapDayOnlyInLeapYears() {
        let rule = RecurrenceRule.yearly
        let start = date(2024, 2, 29)
        let result = rule.occurrences(from: start, in: interval(date(2024, 1, 1), date(2033, 1, 1)), calendar: testCalendar)
        #expect(result == [date(2024, 2, 29), date(2028, 2, 29), date(2032, 2, 29)])
    }

    @Test func endAfterCountAndUntil() {
        let countRule = RecurrenceRule(frequency: .daily, end: .afterOccurrences(3))
        let start = date(2026, 5, 1, 7)
        #expect(countRule.occurrences(from: start, in: interval(start, date(2026, 6, 1)), calendar: testCalendar).count == 3)

        let untilRule = RecurrenceRule(frequency: .daily, end: .until(date(2026, 5, 4, 7)))
        #expect(untilRule.occurrences(from: start, in: interval(start, date(2026, 6, 1)), calendar: testCalendar).count == 4)
        #expect(untilRule.nextOccurrence(after: date(2026, 5, 4, 7), start: start, calendar: testCalendar) == nil)
    }

    @Test func nextDueDateAfterCompletingOverdueTask() {
        let rule = RecurrenceRule.daily
        let due = date(2026, 5, 1, 9)
        // Completed three days late in the afternoon: next instance is tomorrow, not in the past.
        let next = rule.nextDueDate(currentDue: due, completedAt: date(2026, 5, 4, 15), calendar: testCalendar)
        #expect(next == date(2026, 5, 5, 9))
    }

    @Test func rawValueRoundTrip() {
        let rule = RecurrenceRule(frequency: .weekly, interval: 2, weekdays: [2, 6], end: .until(date(2026, 12, 31)))
        #expect(RecurrenceRule(rawValue: rule.rawValue) == rule)
        #expect(RecurrenceRule(rawValue: "garbage") == nil)
        #expect(RecurrenceRule(rawValue: nil) == nil)
    }

    @Test func summaries() {
        #expect(RecurrenceRule.daily.summary == "Every day")
        #expect(RecurrenceRule.weekdaysOnly.summary == "Every weekday")
        #expect(RecurrenceRule(frequency: .weekly, interval: 2, weekdays: [1, 2]).summary == "Every 2 weeks on Mon, Sun")
    }
}
