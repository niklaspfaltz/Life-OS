import Foundation
import Testing
@testable import StandardCore

@Suite struct TaskTimeFrameTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return c
    }()

    func day(_ d: Int, _ h: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))!
    }

    @Test func taskShowsInTodayOnlyInsideItsFrame() {
        let task = TaskSnapshot(title: "Buy present", dueDate: calendar.startOfDay(for: day(18)), notBefore: calendar.startOfDay(for: day(14)))
        let today = TaskQuery(view: .today)
        let upcoming = TaskQuery(view: .upcoming)
        #expect(today.apply(to: [task], now: day(12), calendar: calendar).isEmpty)
        #expect(upcoming.apply(to: [task], now: day(12), calendar: calendar).count == 1)
        #expect(today.apply(to: [task], now: day(15), calendar: calendar).count == 1)
        #expect(upcoming.apply(to: [task], now: day(15), calendar: calendar).isEmpty)
        #expect(task.isInWindow(on: day(18), calendar: calendar))
        #expect(!task.isInWindow(on: day(19), calendar: calendar))
    }

    @Test func frameWithoutDueStaysOpen() {
        let task = TaskSnapshot(title: "Clear the cellar", notBefore: calendar.startOfDay(for: day(14)))
        #expect(!task.hasStarted(on: day(13), calendar: calendar))
        #expect(TaskQuery(view: .upcoming).apply(to: [task], now: day(13), calendar: calendar).count == 1)
        #expect(TaskQuery(view: .today).apply(to: [task], now: day(20), calendar: calendar).count == 1)
    }

    @Test func taskWithoutFrameIsUnchanged() {
        let task = TaskSnapshot(title: "Call", dueDate: calendar.startOfDay(for: day(20)))
        #expect(task.hasStarted(on: day(1), calendar: calendar))
        #expect(!task.isInWindow(on: day(15), calendar: calendar))
        #expect(TaskQuery(view: .today).apply(to: [task], now: day(15), calendar: calendar).isEmpty)
    }

    @Test func claudeSeesTheStart() {
        let task = TaskSnapshot(title: "Buy present", notBefore: calendar.startOfDay(for: day(14)))
        let record = BridgePayloadBuilder(calendar: calendar).task(task, updatedAt: day(1))
        guard case .object(let payload) = record.payload else { Issue.record("payload"); return }
        #expect(payload["startsOn"] != nil)
    }
}
