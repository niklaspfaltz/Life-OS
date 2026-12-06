import Foundation
import Testing
@testable import StandardCore

@Suite struct SchedulingTests {
    let day = date(2026, 6, 10)
    var window: DateInterval { interval(date(2026, 6, 10, 9), date(2026, 6, 10, 17)) }

    func event(_ id: String, _ startHour: Int, _ startMinute: Int, _ endHour: Int, _ endMinute: Int) -> SchedulableItem {
        SchedulableItem(id: id, title: id, interval: interval(date(2026, 6, 10, startHour, startMinute), date(2026, 6, 10, endHour, endMinute)),
                        source: .externalEvent, isFixed: true)
    }

    @Test func freeSlotsAroundBusyTimeAndOutsideWindow() {
        let busy = [
            interval(date(2026, 6, 10, 8), date(2026, 6, 10, 9, 30)),   // starts before the window
            interval(date(2026, 6, 10, 11), date(2026, 6, 10, 12)),
            interval(date(2026, 6, 10, 11, 30), date(2026, 6, 10, 12, 30)), // overlaps previous
            interval(date(2026, 6, 10, 16, 50), date(2026, 6, 10, 18)),
        ]
        let slots = FreeSlotFinder.freeSlots(in: window, busy: busy, minimumDuration: 15 * 60)
        #expect(slots == [
            interval(date(2026, 6, 10, 9, 30), date(2026, 6, 10, 11)),
            interval(date(2026, 6, 10, 12, 30), date(2026, 6, 10, 16, 50)),
        ])
    }

    @Test func conflictsDetectOverlapsButNotTouching() {
        let items = [event("A", 9, 0, 10, 0), event("B", 9, 30, 11, 0), event("C", 11, 0, 12, 0), event("D", 10, 45, 11, 15)]
        let conflicts = ConflictDetector.conflicts(in: items)
        let pairs = Set(conflicts.map { [$0.first.id, $0.second.id].sorted().joined(separator: "-") })
        #expect(pairs == ["A-B", "B-D", "C-D"])
        #expect(ConflictDetector.conflicts(of: interval(date(2026, 6, 10, 10), date(2026, 6, 10, 10, 30)), with: items).map(\.id) == ["B"])
    }

    @Test func plannerPlacesUrgentTasksFirstWithBreaksAroundAppointments() {
        let fixed = [event("Meeting", 10, 0, 11, 0)]
        let tasks = [
            PlannableTask(id: UUID(), title: "Low priority", estimatedMinutes: 30, priority: .low, dueDate: nil),
            PlannableTask(id: UUID(), title: "Overdue", estimatedMinutes: 45, priority: .medium, dueDate: date(2026, 6, 8)),
            PlannableTask(id: UUID(), title: "High today", estimatedMinutes: 60, priority: .high, dueDate: date(2026, 6, 10)),
        ]
        let plan = DayPlanner.suggest(window: window, fixed: fixed, tasks: tasks, calendar: testCalendar)
        let taskBlocks = plan.blocks.filter { $0.kind == .task }
        #expect(taskBlocks.map(\.title) == ["Overdue", "High today", "Low priority"])
        // Overdue 9:00–9:45, break 9:45–9:55, then the 60-min task does not fit before 10:00 → after the meeting.
        #expect(taskBlocks[0].interval == interval(date(2026, 6, 10, 9), date(2026, 6, 10, 9, 45)))
        #expect(taskBlocks[1].interval.start == date(2026, 6, 10, 11))
        #expect(taskBlocks[2].interval.start == date(2026, 6, 10, 12, 10))
        // No block overlaps the meeting.
        #expect(plan.blocks.allSatisfy { ConflictDetector.conflicts(of: $0.interval, with: fixed).isEmpty })
        #expect(plan.unscheduled.isEmpty)
        #expect(plan.load.level == .light)
    }

    @Test func plannerSplitsLongTasksAndReportsOverflowAndEstimates() {
        let long = PlannableTask(id: UUID(), title: "Thesis", estimatedMinutes: 200, priority: .high, dueDate: nil)
        let unestimated = PlannableTask(id: UUID(), title: "Email", estimatedMinutes: nil, priority: .medium, dueDate: nil)
        let huge = PlannableTask(id: UUID(), title: "Huge", estimatedMinutes: 400, priority: .low, dueDate: nil)
        let plan = DayPlanner.suggest(window: window, fixed: [], tasks: [long, unestimated, huge], calendar: testCalendar)
        let thesisBlocks = plan.blocks.filter { $0.taskID == long.id }
        #expect(thesisBlocks.map { Int($0.interval.duration / 60) } == [90, 90, 20])
        #expect(plan.estimatedTaskIDs == [unestimated.id])
        #expect(plan.unscheduled.map(\.title) == ["Huge"])
        #expect(plan.load.level == .overloaded)
    }

    @Test func plannerDoesNotScheduleIntoThePast() {
        let task = PlannableTask(id: UUID(), title: "Write", estimatedMinutes: 30, priority: .none, dueDate: nil)
        let plan = DayPlanner.suggest(window: window, fixed: [], tasks: [task], now: date(2026, 6, 10, 13, 2), calendar: testCalendar)
        #expect(plan.blocks.first?.interval.start == date(2026, 6, 10, 13, 5))
    }

    @Test func dayLoadLevels() {
        let load = DayLoadAnalyzer.analyze(window: window, fixed: [interval(date(2026, 6, 10, 9), date(2026, 6, 10, 13))], taskMinutes: 200)
        #expect(load.busyMinutes == 240)
        #expect(load.freeMinutes == 240)
        #expect(load.level == .balanced)
        #expect(DayLoadAnalyzer.analyze(window: window, fixed: [window], taskMinutes: 10).level == .overloaded)
    }

    @Test func reschedulerMovesOnlyUnfinishedTasksOfThatDay() {
        let open = TaskSnapshot(title: "Open", dueDate: date(2026, 6, 10), createdAt: day)
        let scheduled = TaskSnapshot(title: "Block", scheduledStart: date(2026, 6, 10, 15), createdAt: day)
        let done = TaskSnapshot(title: "Done", dueDate: date(2026, 6, 10), isCompleted: true, createdAt: day)
        let other = TaskSnapshot(title: "Other day", dueDate: date(2026, 6, 12), createdAt: day)
        let moves = Rescheduler.movesForUnfinished(tasks: [open, scheduled, done, other], from: day, to: date(2026, 6, 11, 9), calendar: testCalendar)
        #expect(Set(moves.map(\.taskID)) == [open.id, scheduled.id])
        #expect(moves.allSatisfy { $0.newDueDate == date(2026, 6, 11) })
    }
}
