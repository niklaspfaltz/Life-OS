import Foundation
import SwiftData
import StandardCore

/// Builds the `WidgetSnapshot` the widgets render from (docs/ARCHITECTURE.md §5.4).
@MainActor
public final class WidgetSnapshotBuilder {
    private let context: ModelContext
    public var calendar: Calendar

    public init(context: ModelContext, calendar: Calendar = .current) {
        self.context = context
        self.calendar = calendar
    }

    /// - Parameters:
    ///   - appleEvents: today's and tomorrow's Apple Calendar occurrences (already filtered by the user's calendar choice).
    ///   - sleepNights: recent nights from Health, nil when Health is not connected.
    ///   - focus: the running focus timer, if any.
    ///   - accent: the accent the user chose, so widgets match the app.
    public func build(displayName: String?, appleEvents: [AgendaEvent], sleepNights: [SleepNight]?,
                      focus: FocusTimerState?, accent: AccentPreset = .champagne, now: Date = Date()) -> WidgetSnapshot {
        let today = calendar.startOfDay(for: now)
        let dayAfterTomorrow = DayMath.addDays(2, to: today, calendar: calendar)
        let window = DateInterval(start: today, end: dayAfterTomorrow)

        // Events: STANDARD + Apple, today and tomorrow, still relevant.
        let standardEvents = fetch(StandardEvent.self).flatMap { $0.occurrences(in: window, calendar: calendar) }
        let events = CalendarGrid.deduplicate(standardEvents + appleEvents)
            .filter { $0.end > now || $0.isAllDay && calendar.isDate($0.start, inSameDayAs: now) }
            .sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
            .prefix(10)
            .map { WidgetSnapshot.Event(id: $0.id, title: $0.title, start: $0.start, end: $0.end, isAllDay: $0.isAllDay,
                                        colorHex: $0.colorHex, location: $0.location) }

        // Tasks: the Today view.
        let taskSnapshots = fetch(TaskItem.self).map { [windows = windowStarts] in $0.snapshot(windows: windows) }
        let todayTasks = TaskQuery(view: .today).apply(to: taskSnapshots, now: now, calendar: calendar)
        let progress = DailyTaskProgress.compute(tasks: taskSnapshots, now: now, calendar: calendar)
        let widgetTasks = todayTasks.filter { !$0.isCompleted }.prefix(8).map {
            WidgetSnapshot.TaskItem(id: $0.id, title: $0.title, dueDate: $0.dueDate, priority: $0.priority,
                                    isCompleted: $0.isCompleted, isOverdue: $0.isOverdue(now: now, calendar: calendar))
        }

        // Habits scheduled today.
        let habits = fetch(Habit.self).filter { !$0.isArchived && $0.schedule.isScheduled(on: today, calendar: calendar) }
            .sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
            .map { habit in
                let snapshot = habit.snapshot
                return WidgetSnapshot.Habit(id: habit.id, name: habit.name, symbol: habit.symbol, colorHex: habit.colorHex,
                                            isDoneToday: habit.isDone(on: today, calendar: calendar),
                                            streak: HabitStreakCalculator.streak(for: snapshot, today: today, calendar: calendar).current)
            }

        // Sleep.
        var sleep: WidgetSnapshot.Sleep?
        if let nights = sleepNights {
            let lastNight = nights.filter { calendar.isDate($0.day, inSameDayAs: today) && $0.asleep > 0 }.first
            let weekStart = DayMath.addDays(-7, to: today, calendar: calendar)
            let week = SleepAnalyzer.summary(of: nights.filter { $0.day > weekStart && $0.day <= today }, calendar: calendar)
            sleep = WidgetSnapshot.Sleep(lastNightSeconds: lastNight?.asleep, weekAverageSeconds: week.averageAsleep,
                                         bedtime: lastNight?.bedtime, wakeTime: lastNight?.wakeTime)
        }

        // Focus today.
        let todayInterval = DayMath.dayInterval(containing: now, calendar: calendar)
        let sessions = fetch(FocusSession.self).filter { todayInterval.contains($0.startedAt) }
        var focusSeconds = sessions.reduce(0) { $0 + $1.focusedSeconds }
        if let focus, focus.status == .running || focus.status == .paused { focusSeconds += focus.focusedSeconds(now: now) }

        // Goals: active, nearest deadline first.
        let goals = fetch(Goal.self).filter { !$0.isArchived && $0.completedAt == nil }
            .sorted { ($0.deadline ?? .distantFuture, $0.createdAt) < ($1.deadline ?? .distantFuture, $1.createdAt) }
            .prefix(4)
            .map { WidgetSnapshot.Goal(id: $0.id, title: $0.title, progress: $0.snapshot.progress, deadline: $0.deadline) }

        // Journal.
        let journalDays = fetch(JournalEntry.self).map(\.day)
        let journal = WidgetSnapshot.Journal(
            hasEntryToday: journalDays.contains { calendar.isDate($0, inSameDayAs: today) },
            streakDays: JournalStatistics.writingStreak(entryDays: journalDays, today: today, calendar: calendar),
            prompt: JournalPrompts.prompt(for: today, calendar: calendar))

        // Collector: counts and an item of the day (favourites first, stable for the day).
        let items = fetch(CollectorItem.self)
        let owned = items.filter { !$0.isWishlist }
        let pool = owned.filter(\.isFavorite).isEmpty ? owned : owned.filter(\.isFavorite)
        let featured = pool.sorted { $0.id.uuidString < $1.id.uuidString }
            .dropFirst(pool.isEmpty ? 0 : DayMath.daysBetween(Date(timeIntervalSince1970: 0), today, calendar: calendar) % pool.count)
            .first
        let collector = WidgetSnapshot.Collector(ownedCount: owned.count, wishlistCount: items.count - owned.count,
                                                 featuredName: featured?.name, featuredBrand: featured?.brand, featuredItemID: featured?.id)

        // Insights: this week.
        let exporter = RecordExporter(context: context, calendar: calendar)
        let week = InsightsCalculator.weekly(containing: now, input: exporter.insightsInput(sleepNights: nil), calendar: calendar, now: now)
        let insights = WidgetSnapshot.Insights(weekTasksCompleted: week.tasksCompleted, weekFocusMinutes: week.focusMinutes,
                                               weekHabitRate: week.habitCompletionRate?.value,
                                               dailyCompleted: week.days.map(\.tasksCompleted))

        return WidgetSnapshot(generatedAt: now, displayName: displayName?.isEmpty == true ? nil : displayName,
                              events: Array(events), tasks: Array(widgetTasks),
                              tasksRemainingToday: progress.total - progress.completed, tasksCompletedToday: progress.completed,
                              habits: habits, sleep: sleep, focus: focus, focusMinutesToday: Int(focusSeconds / 60),
                              goals: Array(goals), journal: journal, collector: collector, insights: insights,
                              accent: accent.rawValue)
    }

    /// Task id → start of its time frame (`TaskWindow`).
    private var windowStarts: [UUID: Date] {
        Dictionary(fetch(TaskWindow.self).map { ($0.taskID, $0.notBefore) }, uniquingKeysWith: { first, _ in first })
    }

    private func fetch<T: PersistentModel>(_ type: T.Type) -> [T] {
        (try? context.fetch(FetchDescriptor<T>())) ?? []
    }
}
