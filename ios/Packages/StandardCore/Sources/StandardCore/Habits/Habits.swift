import Foundation

/// When a habit is expected.
public enum HabitSchedule: Codable, Hashable, Sendable {
    case daily
    /// 1 = Sunday … 7 = Saturday.
    case weekdays(Set<Int>)
    /// Any days, N times per calendar week.
    case timesPerWeek(Int)

    public func isScheduled(on day: Date, calendar: Calendar) -> Bool {
        switch self {
        case .daily, .timesPerWeek: return true
        case .weekdays(let days): return days.contains(calendar.component(.weekday, from: day))
        }
    }

    public var isWeekly: Bool {
        if case .timesPerWeek = self { return true }
        return false
    }

    public var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    public init(rawValue: String?) {
        if let rawValue, let value = try? JSONDecoder().decode(HabitSchedule.self, from: Data(rawValue.utf8)) {
            self = value
        } else {
            self = .daily
        }
    }

    public var summary: String {
        switch self {
        case .daily: return "Every day"
        case .weekdays(let days):
            if days == [2, 3, 4, 5, 6] { return "Weekdays" }
            if days == [1, 7] { return "Weekends" }
            let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
            return days.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { names[$0 - 1] }.joined(separator: ", ")
        case .timesPerWeek(let n): return n == 1 ? "Once a week" : "\(n)× a week"
        }
    }
}

public enum HabitRoutine: String, Codable, CaseIterable, Sendable {
    case morning, evening, anytime
}

public struct HabitSnapshot: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var name: String
    public var schedule: HabitSchedule
    public var routine: HabitRoutine
    public var createdAt: Date
    public var isArchived: Bool
    /// Start-of-day dates on which the habit was completed (duplicates allowed, they are normalised).
    public var completionDays: [Date]

    public init(id: UUID = UUID(), name: String, schedule: HabitSchedule = .daily, routine: HabitRoutine = .anytime,
                createdAt: Date, isArchived: Bool = false, completionDays: [Date] = []) {
        self.id = id
        self.name = name
        self.schedule = schedule
        self.routine = routine
        self.createdAt = createdAt
        self.isArchived = isArchived
        self.completionDays = completionDays
    }
}

public struct HabitStreak: Equatable, Sendable, Codable {
    public enum Unit: String, Codable, Sendable { case days, weeks }
    public var current: Int
    public var longest: Int
    public var unit: Unit
}

public enum HabitStreakCalculator {
    /// Normalised set of completion days (start of day).
    static func completedDays(_ habit: HabitSnapshot, calendar: Calendar) -> Set<Date> {
        Set(habit.completionDays.map { calendar.startOfDay(for: $0) })
    }

    /// Current and longest streak.
    ///
    /// Daily/weekday habits count consecutive *scheduled* days; unscheduled days neither
    /// extend nor break a streak. Today counts if done, but an open today does not break
    /// the streak (the day is not over). Weekly-target habits count consecutive weeks in
    /// which the target was met; the current week likewise does not break the streak.
    public static func streak(for habit: HabitSnapshot, today: Date, calendar: Calendar) -> HabitStreak {
        let done = completedDays(habit, calendar: calendar)
        let todayStart = calendar.startOfDay(for: today)
        let firstDay = min(calendar.startOfDay(for: habit.createdAt), done.min() ?? todayStart)

        if case .timesPerWeek(let target) = habit.schedule {
            return weeklyStreak(done: done, target: max(1, target), firstDay: firstDay, today: todayStart, calendar: calendar)
        }

        // Walk from the first day to today.
        var current = 0
        var longest = 0
        var run = 0
        var day = firstDay
        while day <= todayStart {
            if habit.schedule.isScheduled(on: day, calendar: calendar) {
                if done.contains(day) {
                    run += 1
                } else if day != todayStart {
                    run = 0
                }
            } else if done.contains(day) {
                // Bonus completion on an unscheduled day still counts.
                run += 1
            }
            longest = max(longest, run)
            day = DayMath.addDays(1, to: day, calendar: calendar)
        }
        current = run
        return HabitStreak(current: current, longest: longest, unit: .days)
    }

    private static func weeklyStreak(done: Set<Date>, target: Int, firstDay: Date, today: Date, calendar: Calendar) -> HabitStreak {
        var weekStart = DayMath.weekInterval(containing: firstDay, calendar: calendar).start
        let currentWeek = DayMath.weekInterval(containing: today, calendar: calendar).start
        var run = 0
        var longest = 0
        while weekStart <= currentWeek {
            let week = DateInterval(start: weekStart, end: DayMath.addDays(7, to: weekStart, calendar: calendar))
            let count = done.filter { week.contains($0) }.count
            if count >= target {
                run += 1
            } else if weekStart != currentWeek {
                run = 0
            }
            longest = max(longest, run)
            weekStart = week.end
        }
        return HabitStreak(current: run, longest: longest, unit: .weeks)
    }

    /// Fraction of expected completions achieved in `range` (only days after creation count).
    /// Returns nil when nothing was expected in the range.
    public static func completionRate(for habit: HabitSnapshot, in range: DateInterval, calendar: Calendar) -> Double? {
        let done = completedDays(habit, calendar: calendar)
        let created = calendar.startOfDay(for: habit.createdAt)
        let days = DayMath.days(in: range, calendar: calendar).filter { $0 >= created }
        guard !days.isEmpty else { return nil }

        if case .timesPerWeek(let target) = habit.schedule {
            // Pro-rate the weekly target to the number of days of each week inside the range.
            var expected = 0.0
            var achieved = 0.0
            let grouped = Dictionary(grouping: days) { DayMath.weekInterval(containing: $0, calendar: calendar).start }
            for (_, weekDays) in grouped {
                let share = Double(target) * Double(weekDays.count) / 7.0
                let count = Double(weekDays.filter(done.contains).count)
                expected += share
                achieved += min(count, share)
            }
            return expected > 0 ? min(1, achieved / expected) : nil
        }

        let scheduled = days.filter { habit.schedule.isScheduled(on: $0, calendar: calendar) }
        guard !scheduled.isEmpty else { return nil }
        return Double(scheduled.filter(done.contains).count) / Double(scheduled.count)
    }

    /// Whether the habit counts as "done" today (for weekly targets: target already met this week).
    public static func isSatisfied(_ habit: HabitSnapshot, on day: Date, calendar: Calendar) -> Bool {
        let done = completedDays(habit, calendar: calendar)
        let start = calendar.startOfDay(for: day)
        if case .timesPerWeek(let target) = habit.schedule {
            let week = DayMath.weekInterval(containing: start, calendar: calendar)
            return done.filter { week.contains($0) }.count >= target
        }
        return done.contains(start)
    }
}

/// Daily habit progress for the dashboard: habits due today and how many are done.
public struct HabitDayProgress: Equatable, Sendable, Codable {
    public var due: Int
    public var done: Int
    public var fraction: Double { due == 0 ? 0 : Double(done) / Double(due) }

    public static func compute(habits: [HabitSnapshot], day: Date, calendar: Calendar) -> HabitDayProgress {
        let active = habits.filter { !$0.isArchived && $0.schedule.isScheduled(on: day, calendar: calendar) }
        let start = calendar.startOfDay(for: day)
        let done = active.filter { HabitStreakCalculator.completedDays($0, calendar: calendar).contains(start) }
        return HabitDayProgress(due: active.count, done: done.count)
    }
}
