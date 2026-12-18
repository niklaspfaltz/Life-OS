import Foundation
import StandardCore
import StandardData
import StandardShared

/// Clean up (Settings → Clean up): tasks, habits and goals that look forgotten. Nothing is deleted: a task is
/// marked done, a habit or goal archived (and can be restored in its list), or the item is kept out of the list
/// for 60 days.
extension AppModel {
    /// What Clean up lists at `now`.
    public func cleanUpItems(now: Date = Date()) -> [CleanUpItem] {
        let tasks = store.tasks.openTasks().map {
            CleanUpTaskInfo(id: $0.id, title: $0.title, dueDate: $0.dueDate, isCompleted: $0.isCompleted, updatedAt: $0.updatedAt)
        }
        let habits = store.habits.habits(includeArchived: false).map(\.snapshot)
        let goals = store.goals.goals(includeArchived: false).map { goal in
            // A goal moves when it is changed, checked in, or one of its milestones or tasks is done.
            let activity = [goal.updatedAt]
                + (goal.checkIns ?? []).map(\.date)
                + (goal.milestones ?? []).compactMap(\.completedAt)
                + (goal.tasks ?? []).compactMap(\.completedAt)
            return CleanUpGoalInfo(id: goal.id, title: goal.title, createdAt: goal.createdAt, deadline: goal.deadline,
                                   isCompleted: goal.completedAt != nil, isArchived: goal.isArchived,
                                   lastActivity: activity.max() ?? goal.updatedAt)
        }
        return CleanUp.items(tasks: tasks, habits: habits, goals: goals, kept: preferences.cleanUpKept, now: now,
                             calendar: store.tasks.calendar)
    }

    /// Done for a task, archive for a habit or goal. An item that is gone by now is left alone.
    public func resolveCleanUp(_ item: CleanUpItem) throws {
        switch item.kind {
        case .task:
            guard let task = store.tasks.task(id: item.entityID) else { return }
            _ = try store.tasks.setCompleted(task, true)
        case .habit:
            guard let habit = store.habits.habit(id: item.entityID) else { return }
            try store.habits.setArchived(habit, true)
        case .goal:
            guard let goal = store.goals.goal(id: item.entityID) else { return }
            try store.goals.setArchived(goal, true)
        }
    }

    /// Keeps the item out of the list for 60 days.
    public func keepCleanUp(_ item: CleanUpItem, now: Date = Date()) {
        preferences.cleanUpKept = CleanUp.keep(item, in: preferences.cleanUpKept, now: now, calendar: store.tasks.calendar)
    }

    /// The monthly reminder, when it is on and Clean up will list something then.
    func cleanUpReminders(now: Date = Date()) -> [TimedReminder] {
        guard preferences.featureReminders.monthlyCleanUp else { return [] }
        let calendar = store.tasks.calendar
        let date = CleanUp.nextReminderDate(after: now, calendar: calendar)
        let count = cleanUpItems(now: date).count
        guard count > 0 else { return [] }
        return [TimedReminder(id: "cleanup.\(DayMath.dayKey(date, calendar: calendar))", date: date, title: "Time to clean up",
                              body: CleanUp.reminderBody(count: count), link: .cleanUp)]
    }
}
