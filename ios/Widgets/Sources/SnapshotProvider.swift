import StandardCore
import StandardDesign
import StandardShared
import SwiftUI
import WidgetKit

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot

    /// The app has never written a snapshot (not opened yet since install).
    var isEmpty: Bool { snapshot.generatedAt == WidgetSnapshot.empty.generatedAt }
}

/// Every widget renders from the snapshot the app writes to the App Group. The timeline
/// refreshes when the next event starts or ends, at midnight, and at least every 30 minutes.
struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        let snapshot = SharedStore.shared.loadSnapshot()
        StandardTheme.shared.accent = snapshot.accentPreset
        let useSample = context.isPreview && snapshot.generatedAt == WidgetSnapshot.empty.generatedAt
        completion(SnapshotEntry(date: Date(), snapshot: useSample ? .preview : snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let now = Date()
        let snapshot = SharedStore.shared.loadSnapshot()
        // Widgets draw with the accent the user chose in the app.
        StandardTheme.shared.accent = snapshot.accentPreset
        var dates: [Date] = [now]
        for event in snapshot.events where !event.isAllDay {
            if event.start > now { dates.append(event.start) }
            if event.end > now { dates.append(event.end) }
        }
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now) ?? now)
        let limit = min(midnight, now.addingTimeInterval(30 * 60))
        let entries = Set(dates.filter { $0 <= limit }).sorted().map { SnapshotEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .after(limit)))
    }
}

extension WidgetSnapshot {
    /// Sample content for the widget gallery.
    static var preview: WidgetSnapshot {
        let now = Date()
        let calendar = Calendar.current
        let nine = calendar.date(bySettingHour: 9, minute: 30, second: 0, of: now) ?? now
        return WidgetSnapshot(
            generatedAt: now,
            displayName: nil,
            events: [
                Event(id: "a", title: "Design review", start: nine.addingTimeInterval(3600), end: nine.addingTimeInterval(7200), isAllDay: false),
                Event(id: "b", title: "Run", start: nine.addingTimeInterval(9 * 3600), end: nine.addingTimeInterval(10 * 3600), isAllDay: false),
            ],
            tasks: [
                TaskItem(id: UUID(), title: "Book train tickets", dueDate: now, priority: .high, isCompleted: false, isOverdue: false),
                TaskItem(id: UUID(), title: "Reply to Anna", dueDate: now, priority: .medium, isCompleted: false, isOverdue: false),
                TaskItem(id: UUID(), title: "Water plants", dueDate: now, priority: .none, isCompleted: true, isOverdue: false),
            ],
            tasksRemainingToday: 2, tasksCompletedToday: 1,
            habits: [
                Habit(id: UUID(), name: "Read", symbol: "book", colorHex: nil, isDoneToday: true, streak: 12),
                Habit(id: UUID(), name: "Stretch", symbol: "figure.flexibility", colorHex: nil, isDoneToday: false, streak: 4),
                Habit(id: UUID(), name: "No sugar", symbol: "leaf", colorHex: nil, isDoneToday: false, streak: 2),
            ],
            sleep: Sleep(lastNightSeconds: 7.4 * 3600, weekAverageSeconds: 7.1 * 3600, bedtime: nil, wakeTime: nil),
            focusMinutesToday: 75,
            goals: [Goal(id: UUID(), title: "Run a half marathon", progress: 0.62, deadline: nil),
                    Goal(id: UUID(), title: "Read 24 books", progress: 0.4, deadline: nil)],
            journal: Journal(hasEntryToday: false, streakDays: 5, prompt: "What mattered today?"),
            collector: Collector(ownedCount: 14, wishlistCount: 3, featuredName: "Speedmaster", featuredBrand: "Omega", featuredItemID: nil),
            insights: Insights(weekTasksCompleted: 23, weekFocusMinutes: 410, weekHabitRate: 0.78, dailyCompleted: [4, 6, 3, 5, 5, 0, 0])
        )
    }
}
