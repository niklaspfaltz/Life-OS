import Foundation
import StandardCore

extension DataStore {
    /// Saves the evening reflection: first the day's free time with how long it took (so a
    /// day over 24 hours stops here and nothing is saved), then the day's evening entry, then
    /// it completes the planned tasks the user marked done and checks off their habits.
    /// Nothing the user did not answer changes. Returns the entry.
    /// - Parameter freeTimePrefilled: keys of the activities the reflection started with
    ///   (what was logged when it opened); those the user took out are removed.
    @discardableResult
    public func saveEveningReflection(_ review: EveningReview, _ answers: EveningReviewAnswers, freeTimePrefilled: Set<String> = [],
                                      now: Date = Date()) throws -> JournalEntry {
        let logged = freeTime.entries(on: review.day).map(\.snapshot)
        let edits = EveningReviewComposer.freeTimeChanges(answers, logged: logged, prefilled: freeTimePrefilled)
        try freeTime.apply(edits, on: review.day, now: now)
        let entry = try journal.create(
            JournalDraft(day: review.day, title: EveningReviewComposer.title, body: EveningReviewComposer.body(review, answers),
                         mood: answers.mood,
                         gratitude: answers.gratitude.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                         tags: [EveningReviewComposer.tag]),
            reflection: answers.change.trimmingCharacters(in: .whitespacesAndNewlines))
        for id in EveningReviewComposer.tasksToComplete(review, answers) {
            if let task = tasks.task(id: id), !task.isCompleted { _ = try tasks.setCompleted(task, true, at: now) }
        }
        for id in EveningReviewComposer.habitsToCheck(review, answers) {
            if let habit = habits.habit(id: id) { try habits.setDone(habit, true, on: review.day) }
        }
        return entry
    }
}
