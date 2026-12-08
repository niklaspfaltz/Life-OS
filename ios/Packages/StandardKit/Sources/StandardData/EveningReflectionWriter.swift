import Foundation
import StandardCore

extension DataStore {
    /// Saves the evening reflection as the day's evening entry, then completes the planned
    /// tasks the user marked done and checks off their habits. Nothing the user did not
    /// answer changes. Returns the entry.
    @discardableResult
    public func saveEveningReflection(_ review: EveningReview, _ answers: EveningReviewAnswers, now: Date = Date()) throws -> JournalEntry {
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
