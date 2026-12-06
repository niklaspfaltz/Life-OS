import Foundation
import Testing
@testable import StandardCore

@Suite struct TaskTests {
    let now = date(2026, 6, 10, 14) // Wednesday afternoon

    func makeTasks() -> [TaskSnapshot] {
        [
            TaskSnapshot(title: "Overdue report", priority: .high, dueDate: date(2026, 6, 8), createdAt: date(2026, 6, 1)),
            TaskSnapshot(title: "Due today", priority: .low, dueDate: date(2026, 6, 10), createdAt: date(2026, 6, 2)),
            TaskSnapshot(title: "Timed earlier today", dueDate: date(2026, 6, 10, 9), dueHasTime: true, createdAt: date(2026, 6, 3)),
            TaskSnapshot(title: "Scheduled today", scheduledStart: date(2026, 6, 10, 16), createdAt: date(2026, 6, 4)),
            TaskSnapshot(title: "Next week", notes: "Café planning", dueDate: date(2026, 6, 17), tags: ["Work"], createdAt: date(2026, 6, 5)),
            TaskSnapshot(title: "Done today", dueDate: date(2026, 6, 10), isCompleted: true, completedAt: date(2026, 6, 10, 8), createdAt: date(2026, 6, 6)),
            TaskSnapshot(title: "Done last week", isCompleted: true, completedAt: date(2026, 6, 2), createdAt: date(2026, 5, 30)),
            TaskSnapshot(title: "Someday", createdAt: date(2026, 6, 7)),
        ]
    }

    func titles(_ view: TaskView, search: String = "") -> [String] {
        TaskQuery(view: view, searchText: search).apply(to: makeTasks(), now: now, calendar: testCalendar).map(\.title)
    }

    @Test func todayIncludesOverdueScheduledAndCompletedToday() {
        #expect(titles(.today) == ["Overdue report", "Timed earlier today", "Due today", "Scheduled today", "Done today"])
    }

    @Test func upcomingAndScheduled() {
        #expect(titles(.upcoming) == ["Next week"])
        #expect(titles(.scheduled) == ["Scheduled today"])
    }

    @Test func overdueDistinguishesTimedAndAllDayTasks() {
        // "Due today" (all-day) is not overdue during the day; the timed 09:00 task is.
        #expect(Set(titles(.overdue)) == ["Overdue report", "Timed earlier today"])
    }

    @Test func completedNewestFirst() {
        #expect(titles(.completed) == ["Done today", "Done last week"])
    }

    @Test func searchIsCaseAndDiacriticInsensitiveAndCoversNotesAndTags() {
        #expect(titles(.all, search: "cafe") == ["Next week"])
        #expect(titles(.all, search: "WORK") == ["Next week"])
        #expect(titles(.all, search: "report overdue") == ["Overdue report"])
    }

    @Test func tagAndPriorityFilters() {
        let tasks = makeTasks()
        let tagged = TaskQuery(view: .all, tags: ["work"]).apply(to: tasks, now: now, calendar: testCalendar)
        #expect(tagged.map(\.title) == ["Next week"])
        let important = TaskQuery(view: .all, minimumPriority: .high).apply(to: tasks, now: now, calendar: testCalendar)
        #expect(important.map(\.title) == ["Overdue report"])
    }

    @Test func dailyProgress() {
        let progress = DailyTaskProgress.compute(tasks: makeTasks(), now: now, calendar: testCalendar)
        #expect(progress.total == 5)
        #expect(progress.completed == 1)
        #expect(abs(progress.fraction - 0.2) < 0.0001)
    }

    @Test func priorityNames() {
        #expect(TaskPriority(name: "HIGH") == .high)
        #expect(TaskPriority(name: "unknown") == .none)
        #expect(TaskPriority.medium.name == "medium")
    }
}
