import Foundation

/// Device settings for the optional morning and evening notifications.
public struct DailyReminderOptions: Codable, Hashable, Sendable {
    public var morningBriefing = false
    public var briefingMinutes = 7 * 60 + 30
    public var bedtimeReminder = false
    public var sleepGoalMinutes = 8 * 60
    public var preparationMinutes = 45
    public var bedtimeLeadMinutes = 30

    public init() {}

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        morningBriefing = (try? c.decode(Bool.self, forKey: .morningBriefing)) ?? false
        bedtimeReminder = (try? c.decode(Bool.self, forKey: .bedtimeReminder)) ?? false
        func minutes(_ key: CodingKeys, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
            guard let value = try? c.decode(Int.self, forKey: key), range.contains(value) else { return fallback }
            return value
        }
        briefingMinutes = minutes(.briefingMinutes, briefingMinutes, 0...1439)
        sleepGoalMinutes = minutes(.sleepGoalMinutes, sleepGoalMinutes, 60...960)
        preparationMinutes = minutes(.preparationMinutes, preparationMinutes, 0...240)
        bedtimeLeadMinutes = minutes(.bedtimeLeadMinutes, bedtimeLeadMinutes, 5...180)
    }
}

public struct BedtimeSuggestion: Equatable, Sendable {
    public let appointment: AgendaEvent
    public let wake: Date
    public let bedtime: Date
    public let reminder: Date
    public let sleepMinutes: Int
}

public enum DailyBriefing {
    /// Exclude all-day entries and items the planner treats as free.
    public static func nextAppointment(events: [AgendaEvent], rules: [AvailabilityRule], from start: Date,
                                       before end: Date) -> AgendaEvent? {
        events.filter {
            !$0.isAllDay && $0.start >= start && $0.start < end && $0.end > $0.start &&
                EventClassifier.classify($0, rules: rules).category.blocksTime
        }.min { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    public static func bedtime(forMorning day: Date, events: [AgendaEvent], rules: [AvailabilityRule],
                               options: DailyReminderOptions, calendar: Calendar) -> BedtimeSuggestion? {
        let range = DayMath.dayInterval(containing: day, calendar: calendar)
        guard let event = nextAppointment(events: events, rules: rules, from: range.start, before: range.end) else { return nil }
        // Subtract elapsed time, including across a daylight-saving transition.
        let wake = event.start.addingTimeInterval(-Double(options.preparationMinutes) * 60)
        let bed = wake.addingTimeInterval(-Double(options.sleepGoalMinutes) * 60)
        return BedtimeSuggestion(appointment: event, wake: wake, bedtime: bed,
                                 reminder: bed.addingTimeInterval(-Double(options.bedtimeLeadMinutes) * 60),
                                 sleepMinutes: options.sleepGoalMinutes)
    }

    public static func morningTime(on day: Date, options: DailyReminderOptions, calendar: Calendar) -> Date? {
        guard options.morningBriefing else { return nil }
        let minute = options.briefingMinutes
        // Keep the selected clock time when the local UTC offset changes.
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day,
                             matchingPolicy: .nextTime, repeatedTimePolicy: .first)
    }

    public static func topTasks(_ tasks: [TaskSnapshot], on day: Date, calendar: Calendar) -> [TaskSnapshot] {
        let today = TaskQuery(view: .today).apply(to: tasks, now: day, calendar: calendar)
        return Array(today.filter { !$0.isCompleted }.prefix(3))
    }

    public static func weatherLine(_ report: WeatherReport?, on day: Date, calendar: Calendar) -> String? {
        guard let report, let forecast = report.days.first(where: { calendar.isDate($0.date, inSameDayAs: day) }),
              forecast.high.isFinite, forecast.low.isFinite else { return nil }
        let low = String(format: "%.0f", forecast.low)
        let high = String(format: "%.0f", forecast.high)
        return "\(WeatherCondition(code: forecast.code).title), \(low)–\(high)\(report.unit.symbol)"
    }

    public static func body(for day: Date, events: [AgendaEvent], rules: [AvailabilityRule], tasks: [TaskSnapshot],
                            weather: WeatherReport?, calendar: Calendar) -> String {
        let range = DayMath.dayInterval(containing: day, calendar: calendar)
        var parts: [String] = []
        if let forecast = weatherLine(weather, on: day, calendar: calendar) { parts.append(forecast) }
        if let first = nextAppointment(events: events, rules: rules, from: range.start, before: range.end) {
            let format = DateFormatter()
            format.timeZone = calendar.timeZone
            format.timeStyle = .short
            let time = format.string(from: first.start)
            parts.append("\(time) \(String(first.title.prefix(64)))")
        } else {
            parts.append("No appointments today")
        }
        let titles = topTasks(tasks, on: day, calendar: calendar).map { String($0.title.prefix(50)) }
        parts.append(titles.isEmpty ? "No tasks due" : titles.joined(separator: " · "))
        return parts.joined(separator: "\n")
    }
}
