import Foundation

/// Whether a number comes straight from recorded data or involves an assumption.
public enum MetricProvenance: String, Codable, Sendable { case recorded, estimate }

public struct Metric: Hashable, Sendable, Codable {
    public var value: Double
    public var provenance: MetricProvenance
    public init(_ value: Double, _ provenance: MetricProvenance = .recorded) {
        self.value = value
        self.provenance = provenance
    }
}

public struct InsightsInput: Sendable {
    public var tasks: [TaskSnapshot]
    public var habits: [HabitSnapshot]
    public var focusSessions: [FocusSessionSnapshot]
    /// nil when health data is not available or not authorised (then sleep is omitted, not zero).
    public var sleepNights: [SleepNight]?
    public var goals: [GoalSnapshot]
    public var journalDays: [Date]

    public init(tasks: [TaskSnapshot] = [], habits: [HabitSnapshot] = [], focusSessions: [FocusSessionSnapshot] = [],
                sleepNights: [SleepNight]? = nil, goals: [GoalSnapshot] = [], journalDays: [Date] = []) {
        self.tasks = tasks
        self.habits = habits
        self.focusSessions = focusSessions
        self.sleepNights = sleepNights
        self.goals = goals
        self.journalDays = journalDays
    }
}

public struct DayActivity: Hashable, Sendable, Codable {
    public var day: Date
    public var tasksCompleted: Int
    public var focusMinutes: Int
    public var habitsDone: Int
    public var sleepHours: Double?
}

public struct PeriodSummary: Hashable, Sendable, Codable {
    public var period: DateInterval
    public var tasksCompleted: Int
    public var tasksCreated: Int
    public var tasksOverdueAtEnd: Int
    public var focusMinutes: Int
    public var focusSessions: Int
    public var focusMinutesByCategory: [String: Int]
    /// nil if no habit was expected in the period.
    public var habitCompletionRate: Metric?
    /// nil if no sleep data is available.
    public var averageSleepHours: Metric?
    public var journalEntries: Int
    public var activeGoals: Int
    public var averageGoalProgress: Metric?
    public var days: [DayActivity]
    /// Change of completed tasks vs. previous period of the same length (nil if not comparable).
    public var tasksCompletedChange: Int?
    public var focusMinutesChange: Int?
}

/// Computes summaries strictly from recorded data. No composite "productivity score".
public enum InsightsCalculator {
    public static func summary(for period: DateInterval, input: InsightsInput, calendar: Calendar,
                               now: Date, includeComparison: Bool = true) -> PeriodSummary {
        let completed = input.tasks.filter { task in task.completedAt.map(period.containsHalfOpen) ?? false }
        let created = input.tasks.filter { period.containsHalfOpen($0.createdAt) }
        let endReference = min(period.end, now)
        let overdue = input.tasks.filter { $0.isOverdue(now: endReference, calendar: calendar) && $0.createdAt < period.end }

        let sessions = input.focusSessions.filter { period.containsHalfOpen($0.startedAt) }
        let focusMinutes = Int(sessions.reduce(0) { $0 + $1.focusedSeconds } / 60)
        var byCategory: [String: Int] = [:]
        for session in sessions {
            byCategory[session.category ?? "Uncategorised", default: 0] += Int(session.focusedSeconds / 60)
        }

        // Habit completion rate: weighted by expected completions, only up to "now".
        let habitRange = DateInterval(start: period.start, end: max(period.start, min(period.end, DayMath.addDays(1, to: calendar.startOfDay(for: now), calendar: calendar))))
        let rates = input.habits.filter { !$0.isArchived }.compactMap { HabitStreakCalculator.completionRate(for: $0, in: habitRange, calendar: calendar) }
        let habitRate = rates.isEmpty ? nil : Metric(rates.reduce(0, +) / Double(rates.count))

        var sleepMetric: Metric?
        if let nights = input.sleepNights {
            let inPeriod = nights.filter { period.containsHalfOpen($0.day) && $0.asleep > 0 }
            if !inPeriod.isEmpty {
                sleepMetric = Metric(inPeriod.reduce(0) { $0 + $1.asleep } / Double(inPeriod.count) / 3600)
            }
        }

        let activeGoals = input.goals.filter { $0.completedAt == nil }
        let goalProgress = activeGoals.isEmpty ? nil : Metric(activeGoals.reduce(0) { $0 + $1.progress } / Double(activeGoals.count))

        let days: [DayActivity] = DayMath.days(in: period, calendar: calendar).map { day in
            let interval = DayMath.dayInterval(containing: day, calendar: calendar)
            let sleep = input.sleepNights?.first { calendar.isDate($0.day, inSameDayAs: day) }.map { $0.asleep / 3600 }
            return DayActivity(
                day: day,
                tasksCompleted: completed.filter { interval.containsHalfOpen($0.completedAt!) }.count,
                focusMinutes: Int(sessions.filter { interval.containsHalfOpen($0.startedAt) }.reduce(0) { $0 + $1.focusedSeconds } / 60),
                habitsDone: input.habits.reduce(0) { total, habit in
                    total + (HabitStreakCalculator.completedDays(habit, calendar: calendar).contains(day) ? 1 : 0)
                },
                sleepHours: sleep
            )
        }

        var taskChange: Int?
        var focusChange: Int?
        if includeComparison {
            let previous = DateInterval(start: period.start.addingTimeInterval(-period.duration), end: period.start)
            let prior = summary(for: previous, input: input, calendar: calendar, now: now, includeComparison: false)
            taskChange = completed.count - prior.tasksCompleted
            focusChange = focusMinutes - prior.focusMinutes
        }

        return PeriodSummary(
            period: period,
            tasksCompleted: completed.count,
            tasksCreated: created.count,
            tasksOverdueAtEnd: overdue.count,
            focusMinutes: focusMinutes,
            focusSessions: sessions.count,
            focusMinutesByCategory: byCategory,
            habitCompletionRate: habitRate,
            averageSleepHours: sleepMetric,
            journalEntries: input.journalDays.filter(period.containsHalfOpen).count,
            activeGoals: activeGoals.count,
            averageGoalProgress: goalProgress,
            days: days,
            tasksCompletedChange: taskChange,
            focusMinutesChange: focusChange
        )
    }

    public static func weekly(containing date: Date, input: InsightsInput, calendar: Calendar, now: Date) -> PeriodSummary {
        summary(for: DayMath.weekInterval(containing: date, calendar: calendar), input: input, calendar: calendar, now: now)
    }

    public static func monthly(containing date: Date, input: InsightsInput, calendar: Calendar, now: Date) -> PeriodSummary {
        let month = DayMath.monthInterval(containing: date, calendar: calendar)
        var result = summary(for: month, input: input, calendar: calendar, now: now, includeComparison: false)
        // Compare with the previous calendar month (months differ in length).
        let previousStart = calendar.date(byAdding: .month, value: -1, to: month.start) ?? month.start
        let previous = DayMath.monthInterval(containing: previousStart, calendar: calendar)
        let prior = summary(for: previous, input: input, calendar: calendar, now: now, includeComparison: false)
        result.tasksCompletedChange = result.tasksCompleted - prior.tasksCompleted
        result.focusMinutesChange = result.focusMinutes - prior.focusMinutes
        return result
    }
}

extension DateInterval {
    /// `contains` that excludes the end (Foundation's `contains` includes it).
    public func containsHalfOpen(_ date: Date) -> Bool { date >= start && date < end }
}
