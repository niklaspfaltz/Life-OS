import Foundation
import XCTest
import StandardCore
import StandardData

/// The journal on the device: the chosen design and schedule are kept and carry over from
/// earlier builds, and the evening reflection becomes the day's entry while ticking off the
/// planned tasks and habits the user marked done, and nothing else.
final class JournalReflectionStoreTests: XCTestCase {
    private var suiteName: String!

    override func setUp() {
        suiteName = "standard.tests.journal.\(UUID().uuidString)"
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private func defaults() throws -> UserDefaults { try XCTUnwrap(UserDefaults(suiteName: suiteName)) }

    @MainActor
    func testDesignAndScheduleAreKeptAndReset() throws {
        let preferences = PreferencesStore(defaults: try defaults())
        XCTAssertEqual(preferences.journalStyle, .classic, "New installs start with the classic page")
        XCTAssertEqual(preferences.journalSchedule, JournalSchedule())
        XCTAssertTrue(preferences.journalSerif)

        preferences.journalStyle = .typewriter
        preferences.journalSchedule = JournalSchedule(moments: .both, morningMinutes: 6 * 60 + 45, reminders: true)
        preferences.eveningReflectionShownDay = "2026-06-10"
        preferences.guideVersionSeen = 1

        let reopened = PreferencesStore(defaults: try defaults())
        XCTAssertEqual(reopened.journalStyle, .typewriter)
        XCTAssertFalse(reopened.journalSerif)
        XCTAssertEqual(reopened.journalSchedule.moments, .both)
        XCTAssertEqual(reopened.journalSchedule.morningMinutes, 6 * 60 + 45)
        XCTAssertEqual(reopened.eveningReflectionShownDay, "2026-06-10")
        XCTAssertEqual(reopened.guideVersionSeen, 1)

        reopened.reset()
        XCTAssertEqual(reopened.journalStyle, .classic)
        XCTAssertEqual(reopened.journalSchedule, JournalSchedule())
        XCTAssertNil(reopened.eveningReflectionShownDay)
        XCTAssertEqual(reopened.guideVersionSeen, 0)
    }

    @MainActor
    func testSettingsFromEarlierBuildsCarryOver() throws {
        let defaults = try defaults()
        defaults.set(try JSONEncoder().encode(false), forKey: "journalSerif")
        var notifications = NotificationPreferences()
        notifications.journalReminderMinutes = 20 * 60 + 30
        defaults.set(try JSONEncoder().encode(notifications), forKey: "notifications")

        let preferences = PreferencesStore(defaults: defaults)
        XCTAssertEqual(preferences.journalStyle, .minimal, "Sans-serif type was the minimal page")
        XCTAssertEqual(preferences.journalSchedule.moments, .evening)
        XCTAssertTrue(preferences.journalSchedule.reminders, "The old evening reminder keeps reminding")
        XCTAssertEqual(preferences.journalSchedule.eveningMinutes, 20 * 60 + 30)
    }

    @MainActor
    func testTheReflectionBecomesTheEntryAndTicksOffWhatWasDone() throws {
        let store = try DataStore.inMemory()
        let calendar = store.journal.calendar
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 21)))
        func at(_ hour: Int) throws -> Date { try XCTUnwrap(calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)) }

        let tax = try store.tasks.create(TaskDraft(title: "Tax return", dueHasTime: false, priority: .medium))
        let call = try store.tasks.create(TaskDraft(title: "Call the bank", dueHasTime: false, priority: .medium))
        let read = try store.habits.create(HabitDraft(name: "Read", schedule: .daily, routine: .evening))
        _ = try store.habits.create(HabitDraft(name: "Stretch", schedule: .daily, routine: .evening))
        try store.planner.addBlock(PlannedBlock(title: "Tax return", interval: DateInterval(start: try at(7), end: try at(8)),
                                                kind: .task, taskID: tax.id), on: day)
        try store.planner.addBlock(PlannedBlock(title: "Call the bank", interval: DateInterval(start: try at(12), end: try at(13)),
                                                kind: .task, taskID: call.id), on: day)
        try store.planner.addBlock(PlannedBlock(title: "Go for a run", interval: DateInterval(start: try at(18), end: try at(19)),
                                                kind: .personal), on: day)

        let review = store.exporter.eveningReview(day: day, appleEvents: [], profile: PlanningProfile())
        XCTAssertEqual(review.plan.map(\.title), ["Tax return", "Call the bank", "Go for a run"])
        XCTAssertEqual(Set(review.habits.map(\.name)), ["Read", "Stretch"])
        XCTAssertGreaterThan(review.freeMinutes, 0)

        let taxItem = try XCTUnwrap(review.plan.first { $0.taskID == tax.id })
        let runItem = try XCTUnwrap(review.plan.first { $0.title == "Go for a run" })
        var answers = EveningReviewAnswers(done: [taxItem.id], notDone: [runItem.id], habitsDone: [read.id],
                                           highlight: "Dinner with Mia.", change: "Start earlier.", mood: .good,
                                           gratitude: ["Sunshine", " ", ""])
        answers.addFreeTime("Board games")

        let entry = try store.saveEveningReflection(review, answers, now: day)
        XCTAssertEqual(entry.title, EveningReviewComposer.title)
        XCTAssertEqual(entry.tags, [EveningReviewComposer.tag])
        XCTAssertEqual(entry.body, "Dinner with Mia.\n\nFree time: Board games (30 min).\nDone: Tax return, Read.\nNot done: Go for a run.")
        let freeTime = store.freeTime.entries(on: day)
        XCTAssertEqual(freeTime.map(\.activity), ["Board games"], "Free time is logged with the reflection")
        XCTAssertEqual(freeTime.map(\.minutes), [EveningReviewAnswers.defaultFreeTimeMinutes])
        XCTAssertEqual(entry.reflection, "Start earlier.")
        XCTAssertEqual(entry.mood, .good)
        XCTAssertEqual(entry.gratitude, ["Sunshine"])
        XCTAssertTrue(calendar.isDate(entry.day, inSameDayAs: day))

        XCTAssertTrue(try XCTUnwrap(store.tasks.task(id: tax.id)).isCompleted, "Marked done: completed")
        XCTAssertFalse(try XCTUnwrap(store.tasks.task(id: call.id)).isCompleted, "Not answered: unchanged")
        let after = store.exporter.eveningReview(day: day, appleEvents: [], profile: PlanningProfile())
        XCTAssertEqual(after.habits.first { $0.name == "Read" }?.isDone, true, "Checked off for the day")
        XCTAssertEqual(after.habits.first { $0.name == "Stretch" }?.isDone, false, "Not answered: unchanged")
        XCTAssertEqual(store.journal.entries(on: day).count, 1)
    }
}
