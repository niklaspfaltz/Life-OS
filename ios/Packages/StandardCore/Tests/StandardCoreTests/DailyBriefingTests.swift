import Foundation
import Testing
@testable import StandardCore

@Suite struct DailyBriefingTests {
    let day = date(2026, 12, 9)

    func event(_ title: String, hour: Int, allDay: Bool = false, free: Bool = false) -> AgendaEvent {
        let time = date(2026, 12, 9, hour)
        return AgendaEvent(id: title, title: title, start: time, end: time.addingTimeInterval(3600),
                           isAllDay: allDay, source: .apple, showsAsFree: free)
    }

    @Test func oldReminderSwitchesSurviveAndNewOnesStayOff() throws {
        var reminders = try JSONDecoder().decode(FeatureReminders.self, from: Data(#"{"monthlyCleanUp":true}"#.utf8))
        #expect(reminders.monthlyCleanUp)
        #expect(!reminders.daily.morningBriefing && !reminders.daily.bedtimeReminder)
        reminders.daily.bedtimeReminder = true
        let restored = try JSONDecoder().decode(FeatureReminders.self, from: JSONEncoder().encode(reminders))
        #expect(restored == reminders)
    }

    @Test func missingAndInvalidSettingsUseIndependentDefaults() throws {
        let defaults = try JSONDecoder().decode(DailyReminderOptions.self, from: Data("{}".utf8))
        #expect(defaults == DailyReminderOptions())
        #expect(!defaults.bedtimeReminder && !defaults.morningBriefing)
        #expect(DailyBriefing.morningTime(on: day, options: defaults, calendar: testCalendar) == nil)
        let json = #"{"morningBriefing":true,"briefingMinutes":1499,"sleepGoalMinutes":-5}"#
        let options = try JSONDecoder().decode(DailyReminderOptions.self, from: Data(json.utf8))
        #expect(!options.bedtimeReminder && options.sleepGoalMinutes == 480)
        #expect(DailyBriefing.morningTime(on: day, options: options, calendar: testCalendar) == date(2026, 12, 9, 7, 30))
        let reopened = try JSONDecoder().decode(DailyReminderOptions.self, from: JSONEncoder().encode(options))
        #expect(reopened == options)
    }

    @Test func briefingUsesTheCorrectForecastAndAtMostThreeOpenTasks() {
        let tasks = (1...4).map { TaskSnapshot(title: "Task \($0)", dueDate: day) } +
            [TaskSnapshot(title: "Finished", dueDate: day, isCompleted: true, completedAt: day)]
        let report = WeatherReport(fetchedAt: day, unit: .celsius, temperature: 8, code: 0, isDay: true, hours: [],
                                   days: [.init(date: day, code: 0, high: 13, low: 2)])
        let body = DailyBriefing.body(for: day, events: [event("Later", hour: 16), event("Meeting", hour: 9)],
                                      rules: [], tasks: tasks, weather: report, calendar: testCalendar)
        #expect(body.contains("2–13°C"))
        #expect(body.contains("Meeting") && !body.contains("Later"))
        #expect(!body.contains("Finished"))
        #expect(body.components(separatedBy: "Task ").count == 4)
        #expect(DailyBriefing.weatherLine(report, on: date(2026, 12, 10), calendar: testCalendar) == nil)
    }

    @Test func bedtimeUsesTheFirstBlockingAppointmentAndPersonalLeadTime() throws {
        let ignored = [event("All day", hour: 0, allDay: true), event("Optional", hour: 6, free: true)]
        var options = DailyReminderOptions()
        options.preparationMinutes = 50
        options.bedtimeLeadMinutes = 15
        #expect(DailyBriefing.bedtime(forMorning: day, events: ignored, rules: [], options: options, calendar: testCalendar) == nil)
        let events = ignored + [event("Later", hour: 12), event("Class", hour: 8)]
        let plan = try #require(DailyBriefing.bedtime(forMorning: day, events: events, rules: [], options: options, calendar: testCalendar))
        #expect(plan.appointment.title == "Class")
        #expect(plan.wake == date(2026, 12, 9, 7, 10))
        #expect(plan.bedtime == date(2026, 12, 8, 23, 10))
        #expect(plan.reminder == date(2026, 12, 8, 22, 55))
    }

    @Test func daylightSavingPreservesTheClockForBriefingAndElapsedSleepForBedtime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Zurich"))
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29)))
        var options = DailyReminderOptions()
        options.morningBriefing = true
        let time = try #require(DailyBriefing.morningTime(on: day, options: options, calendar: calendar))
        #expect(calendar.component(.hour, from: time) == 7)
        #expect(calendar.component(.minute, from: time) == 30)
        let appointment = AgendaEvent(id: "a", title: "Meeting", start: time, end: time.addingTimeInterval(600), source: .apple)
        let plan = try #require(DailyBriefing.bedtime(forMorning: day, events: [appointment], rules: [],
                                                    options: options, calendar: calendar))
        #expect(plan.wake.timeIntervalSince(plan.bedtime) == 8 * 3600)
    }
}
