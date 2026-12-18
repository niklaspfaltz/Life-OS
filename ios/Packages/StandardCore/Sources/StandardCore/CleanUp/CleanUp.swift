import Foundation

/// What Clean up lists.
public enum CleanUpKind: String, Hashable, Sendable, CaseIterable {
    case task, habit, goal
}

/// Why Clean up lists an item.
public enum CleanUpReason: Hashable, Sendable {
    /// Due on this day (start of day), more than 30 days ago.
    case overdue(since: Date)
    /// No due date, and not changed since this moment, at least 60 days ago.
    case unchanged(since: Date)
    /// Due but not done for 30 days; last done on this day, or never (`nil`).
    case notDone(since: Date?)
    /// No progress since this moment, at least 60 days ago.
    case noProgress(since: Date)
    /// The deadline was this day (start of day), more than 30 days ago.
    case deadlinePassed(Date)
}

/// A task, habit or goal that looks forgotten.
public struct CleanUpItem: Identifiable, Hashable, Sendable {
    public var kind: CleanUpKind
    public var entityID: UUID
    public var title: String
    public var reason: CleanUpReason

    /// Stable across launches: the key Keep stores.
    public var id: String { "\(kind.rawValue):\(entityID.uuidString)" }

    public init(kind: CleanUpKind, entityID: UUID, title: String, reason: CleanUpReason) {
        self.kind = kind
        self.entityID = entityID
        self.title = title
        self.reason = reason
    }
}

/// What Clean up needs to know about a task.
public struct CleanUpTaskInfo: Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var dueDate: Date?
    public var isCompleted: Bool
    public var updatedAt: Date

    public init(id: UUID, title: String, dueDate: Date?, isCompleted: Bool, updatedAt: Date) {
        self.id = id
        self.title = title
        self.dueDate = dueDate
        self.isCompleted = isCompleted
        self.updatedAt = updatedAt
    }
}

/// What Clean up needs to know about a goal. `lastActivity` is its latest change, check-in, milestone or task done.
public struct CleanUpGoalInfo: Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var deadline: Date?
    public var isCompleted: Bool
    public var isArchived: Bool
    public var lastActivity: Date

    public init(id: UUID, title: String, createdAt: Date, deadline: Date?, isCompleted: Bool, isArchived: Bool,
                lastActivity: Date) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.deadline = deadline
        self.isCompleted = isCompleted
        self.isArchived = isArchived
        self.lastActivity = lastActivity
    }
}

/// Finds tasks, habits and goals that look forgotten. Nothing here changes or deletes anything: the user decides.
public enum CleanUp {
    /// A task with a due date is listed once it is more than this many days overdue.
    public static let overdueDays = 30
    /// A task without a due date is listed once it has not changed for this many days.
    public static let unchangedDays = 60
    /// A habit is listed once it was due but not done for this many days.
    public static let habitIdleDays = 30
    /// A goal is listed once it has had no progress for this many days.
    public static let goalIdleDays = 60
    /// A goal is listed once its deadline is more than this many days past.
    public static let deadlineGraceDays = 30
    /// Keep hides an item for this many days.
    public static let keepDays = 60
    /// The monthly reminder comes on the 1st at this hour.
    public static let reminderHour = 10

    /// The items that look forgotten: tasks, then habits, then goals, each oldest first. Items in `kept` whose
    /// time has not ended are left out.
    public static func items(tasks: [CleanUpTaskInfo], habits: [HabitSnapshot], goals: [CleanUpGoalInfo],
                             kept: [String: Date], now: Date, calendar: Calendar) -> [CleanUpItem] {
        func days(since date: Date) -> Int { DayMath.daysBetween(date, now, calendar: calendar) }
        let today = DayMath.startOfDay(now, calendar: calendar)

        var taskItems: [(since: Date, item: CleanUpItem)] = []
        for task in tasks where !task.isCompleted {
            if let due = task.dueDate {
                guard days(since: due) > overdueDays else { continue }
                let since = DayMath.startOfDay(due, calendar: calendar)
                taskItems.append((since, CleanUpItem(kind: .task, entityID: task.id, title: task.title,
                                                     reason: .overdue(since: since))))
            } else if days(since: task.updatedAt) >= unchangedDays {
                taskItems.append((task.updatedAt, CleanUpItem(kind: .task, entityID: task.id, title: task.title,
                                                              reason: .unchanged(since: task.updatedAt))))
            }
        }

        var habitItems: [(since: Date, item: CleanUpItem)] = []
        for habit in habits where !habit.isArchived && days(since: habit.createdAt) >= habitIdleDays {
            let wasDue = (1...habitIdleDays).contains { offset in
                habit.schedule.isScheduled(on: DayMath.addDays(-offset, to: today, calendar: calendar), calendar: calendar)
            }
            guard wasDue else { continue }
            let lastDone = habit.completionDays.max()
            if let lastDone, days(since: lastDone) < habitIdleDays { continue }
            habitItems.append((lastDone ?? habit.createdAt,
                               CleanUpItem(kind: .habit, entityID: habit.id, title: habit.name, reason: .notDone(since: lastDone))))
        }

        var goalItems: [(since: Date, item: CleanUpItem)] = []
        for goal in goals where !goal.isCompleted && !goal.isArchived {
            if let deadline = goal.deadline, days(since: deadline) > deadlineGraceDays {
                let since = DayMath.startOfDay(deadline, calendar: calendar)
                goalItems.append((since, CleanUpItem(kind: .goal, entityID: goal.id, title: goal.title,
                                                     reason: .deadlinePassed(since))))
            } else if days(since: goal.createdAt) >= goalIdleDays && days(since: goal.lastActivity) >= goalIdleDays {
                goalItems.append((goal.lastActivity, CleanUpItem(kind: .goal, entityID: goal.id, title: goal.title,
                                                                 reason: .noProgress(since: goal.lastActivity))))
            }
        }

        return [taskItems, habitItems, goalItems].flatMap { group in
            group
                .filter { (kept[$0.item.id] ?? .distantPast) <= now }
                .sorted { a, b in
                    if a.since != b.since { return a.since < b.since }
                    if a.item.title != b.item.title { return a.item.title < b.item.title }
                    return a.item.entityID.uuidString < b.item.entityID.uuidString
                }
                .map(\.item)
        }
    }

    /// `kept` with `item` hidden for 60 days from `now`; entries whose time has ended are dropped.
    public static func keep(_ item: CleanUpItem, in kept: [String: Date], now: Date, calendar: Calendar) -> [String: Date] {
        var result = kept.filter { $0.value > now }
        result[item.id] = DayMath.addDays(keepDays, to: now, calendar: calendar)
        return result
    }

    /// The next 1st of a month at 10:00, strictly after `now`.
    public static func nextReminderDate(after now: Date, calendar: Calendar) -> Date {
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? DayMath.startOfDay(now, calendar: calendar)
        let thisMonth = calendar.date(bySettingHour: reminderHour, minute: 0, second: 0, of: monthStart) ?? monthStart
        if thisMonth > now { return thisMonth }
        return calendar.date(byAdding: .month, value: 1, to: thisMonth) ?? thisMonth.addingTimeInterval(31 * 86_400)
    }

    /// The text of the monthly reminder.
    public static func reminderBody(count: Int) -> String {
        count == 1 ? "1 item looks stale." : "\(count) items look stale."
    }
}
