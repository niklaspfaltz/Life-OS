import Foundation
import StandardCore
import StandardData

extension AppModel {
    public func bedtimeForTomorrow(now: Date = Date()) -> BedtimeSuggestion? {
        let calendar = store.planner.calendar
        let tomorrow = DayMath.addDays(1, to: calendar.startOfDay(for: now), calendar: calendar)
        let range = DayMath.dayInterval(containing: tomorrow, calendar: calendar)
        let events = store.planner.occurrences(in: range) + calendarProvider.events(in: range)
        return DailyBriefing.bedtime(forMorning: tomorrow, events: events, rules: preferences.planning.rules,
                                     options: preferences.featureReminders.daily, calendar: calendar)
    }

    /// Reuse the last forecast on this device. Scheduling never requests a location or contacts a weather service.
    func dailyBriefingReminders(now: Date) -> [TimedReminder] {
        let options = preferences.featureReminders.daily
        guard options.morningBriefing || options.bedtimeReminder else { return [] }
        let calendar = store.planner.calendar
        let today = calendar.startOfDay(for: now)
        let horizon = DayMath.addDays(7, to: now, calendar: calendar)
        let events = upcomingEvents(hours: 24 * 10, now: now)
        let tasks = options.morningBriefing ? store.tasks.snapshots(of: store.tasks.openTasks()) : []
        let rules = preferences.planning.rules
        var reminders: [TimedReminder] = []
        // A reminder can be on the evening before the final morning in the window.
        for offset in 0...9 {
            let day = DayMath.addDays(offset, to: today, calendar: calendar)
            let key = DayMath.dayKey(day, calendar: calendar)
            if let fire = DailyBriefing.morningTime(on: day, options: options, calendar: calendar),
               fire > now, fire < horizon {
                let body = DailyBriefing.body(for: fire, events: events, rules: rules, tasks: tasks,
                                              weather: weather.report, calendar: calendar)
                reminders.append(TimedReminder(id: "briefing." + key, date: fire, title: "Good morning",
                                               body: body, link: .dayPlanner))
            }
            if options.bedtimeReminder,
               let plan = DailyBriefing.bedtime(forMorning: day, events: events, rules: rules, options: options, calendar: calendar),
               plan.reminder > now, plan.reminder < horizon {
                reminders.append(TimedReminder(id: "bedtime." + key, date: plan.reminder, title: "Time to wind down",
                                               body: plan.summary, link: .module(.home)))
            }
        }
        return reminders.sorted { $0.date < $1.date }
    }
}

public extension BedtimeSuggestion {
    var summary: String {
        let duration = FreeTimeLog.duration(sleepMinutes)
        let time = bedtime.formatted(date: .omitted, time: .shortened)
        return "For \(duration) of sleep, go to bed by \(time)."
    }
}
