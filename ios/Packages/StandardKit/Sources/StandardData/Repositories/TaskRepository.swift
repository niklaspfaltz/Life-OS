import Foundation
import SwiftData
import StandardCore

/// Tasks, subtasks and lists.
@MainActor
public final class TaskRepository {
    private let changes: ChangeCoordinator
    private var context: ModelContext { changes.context }
    public var calendar: Calendar

    public init(changes: ChangeCoordinator, calendar: Calendar = .current) {
        self.changes = changes
        self.calendar = calendar
    }

    // MARK: Reads

    public func task(id: UUID) -> TaskItem? {
        var descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    public func allTasks() -> [TaskItem] {
        (try? context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    public func openTasks() -> [TaskItem] {
        (try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.isCompleted == false },
                                                      sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    /// Tasks matching a `TaskQuery` (filtering and sorting live in StandardCore).
    public func tasks(matching query: TaskQuery, now: Date = Date()) -> [TaskItem] {
        let models = allTasks()
        let byID = Dictionary(models.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let windows = windowStarts()
        return query.apply(to: models.map { $0.snapshot(windows: windows) }, now: now, calendar: calendar).compactMap { byID[$0.id] }
    }

    // MARK: Time frames

    /// Task id → start of its time frame.
    public func windowStarts() -> [UUID: Date] {
        let windows = (try? context.fetch(FetchDescriptor<TaskWindow>())) ?? []
        // Two devices may each have written one before syncing: the newest wins.
        var result: [UUID: (Date, Date)] = [:]
        for window in windows where (result[window.taskID]?.1 ?? .distantPast) <= window.updatedAt {
            result[window.taskID] = (window.notBefore, window.updatedAt)
        }
        return result.mapValues(\.0)
    }

    public func windowStart(of task: TaskItem) -> Date? { windowStarts()[task.id] }

    /// The task with its time frame, for screens and logic in StandardCore.
    public func snapshot(of task: TaskItem) -> TaskSnapshot { task.snapshot(windows: windowStarts()) }

    public func snapshots(of tasks: [TaskItem]) -> [TaskSnapshot] {
        let windows = windowStarts()
        return tasks.map { $0.snapshot(windows: windows) }
    }

    /// Sets or clears when the task's time frame starts (stored as a whole day). Commits with
    /// the next `commit`; call `saveEdits` or this method's caller commits.
    public func setWindowStart(_ start: Date?, for task: TaskItem) {
        let taskID = task.id
        let existing = (try? context.fetch(FetchDescriptor<TaskWindow>(predicate: #Predicate { $0.taskID == taskID }))) ?? []
        if let start {
            let day = calendar.startOfDay(for: start)
            if let first = existing.first {
                first.notBefore = day
                first.updatedAt = Date()
                existing.dropFirst().forEach(context.delete)
            } else {
                context.insert(TaskWindow(taskID: taskID, notBefore: day))
            }
        } else {
            existing.forEach(context.delete)
        }
        task.updatedAt = Date()
    }

    public func lists() -> [TaskList] {
        (try? context.fetch(FetchDescriptor<TaskList>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.name)]))) ?? []
    }

    public func allTags() -> [String] {
        Array(Set(allTasks().flatMap(\.tags))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    // MARK: Writes

    /// Creates a task. `id` is set when Claude's bridge pre-assigned one.
    @discardableResult
    public func create(_ draft: TaskDraft, id: UUID? = nil, recurrence: RecurrenceRule? = nil, goal: Goal? = nil,
                       subtasks: [String] = [], reminderOffsetMinutes: Int? = nil, scheduledStart: Date? = nil) throws -> TaskItem {
        let task = TaskItem(title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines))
        if let id { task.id = id }
        task.notes = draft.notes ?? ""
        task.dueDate = draft.dueDate
        task.dueHasTime = draft.dueDate != nil && draft.dueHasTime
        task.priority = draft.priority
        task.estimatedMinutes = draft.estimatedMinutes
        task.tags = normalizedTags(draft.tags)
        task.recurrence = recurrence
        task.goal = goal
        task.reminderOffsetMinutes = reminderOffsetMinutes
        task.scheduledStart = scheduledStart
        if let name = draft.listName?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
            task.list = list(named: name, createIfMissing: true)
        }
        context.insert(task)
        for (index, title) in subtasks.enumerated() where !title.trimmingCharacters(in: .whitespaces).isEmpty {
            let subtask = Subtask(title: title, sortOrder: index)
            subtask.task = task
            context.insert(subtask)
        }
        try changes.commit(.tasks)
        return task
    }

    /// Applies a partial update (Claude tools and quick edits).
    public func apply(_ patch: TaskPatch, to task: TaskItem) throws {
        if let title = patch.title { task.title = title }
        if let notes = patch.notes { task.notes = notes }
        if let dueDate = patch.dueDate {
            task.dueDate = dueDate
            if dueDate == nil { task.dueHasTime = false }
        }
        if let hasTime = patch.dueHasTime { task.dueHasTime = task.dueDate != nil && hasTime }
        if let priority = patch.priority { task.priority = priority }
        if let minutes = patch.estimatedMinutes { task.estimatedMinutes = minutes }
        if let start = patch.scheduledStart { task.scheduledStart = start }
        if let tags = patch.tags { task.tags = normalizedTags(tags) }
        task.updatedAt = Date()
        try changes.commit(.tasks)
    }

    /// Saves edits made directly on the model by an editor.
    public func saveEdits(to task: TaskItem) throws {
        task.title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        task.tags = normalizedTags(task.tags)
        if task.dueDate == nil { task.dueHasTime = false }
        task.updatedAt = Date()
        try changes.commit(.tasks)
    }

    /// Completes or reopens a task. Completing a recurring task creates its next occurrence
    /// (with fresh subtasks) so history stays intact.
    @discardableResult
    public func setCompleted(_ task: TaskItem, _ completed: Bool, at now: Date = Date()) throws -> TaskItem? {
        guard task.isCompleted != completed else { return nil }
        task.isCompleted = completed
        task.completedAt = completed ? now : nil
        task.updatedAt = now
        var next: TaskItem?
        if completed, let rule = task.recurrence, let due = task.dueDate,
           let nextDue = rule.nextDueDate(currentDue: due, completedAt: now, calendar: calendar) {
            let copy = TaskItem(title: task.title)
            copy.notes = task.notes
            copy.priority = task.priority
            copy.dueDate = nextDue
            copy.dueHasTime = task.dueHasTime
            copy.estimatedMinutes = task.estimatedMinutes
            copy.tags = task.tags
            copy.category = task.category
            copy.reminderOffsetMinutes = task.reminderOffsetMinutes
            copy.isFlexible = task.isFlexible
            copy.recurrence = rule
            copy.list = task.list
            copy.goal = task.goal
            context.insert(copy)
            for subtask in task.sortedSubtasks {
                let fresh = Subtask(title: subtask.title, sortOrder: subtask.sortOrder)
                fresh.task = copy
                context.insert(fresh)
            }
            // The completed instance no longer repeats; the new one carries the rule.
            task.recurrence = nil
            next = copy
        }
        try changes.commit(.tasks)
        return next
    }

    public func toggleSubtask(_ subtask: Subtask) throws {
        subtask.isCompleted.toggle()
        subtask.task?.updatedAt = Date()
        try changes.commit(.tasks)
    }

    public func addSubtask(_ title: String, to task: TaskItem) throws {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        let subtask = Subtask(title: trimmed, sortOrder: (task.subtasks ?? []).count)
        subtask.task = task
        context.insert(subtask)
        task.updatedAt = Date()
        try changes.commit(.tasks)
    }

    public func deleteSubtask(_ subtask: Subtask) throws {
        subtask.task?.updatedAt = Date()
        context.delete(subtask)
        try changes.commit(.tasks)
    }

    /// Moves unfinished tasks due on `day` (or earlier) to `targetDay` (StandardCore `Rescheduler`).
    @discardableResult
    public func rescheduleUnfinished(from day: Date, to targetDay: Date) throws -> Int {
        let models = openTasks()
        let moves = Rescheduler.movesForUnfinished(tasks: snapshots(of: models), from: day, to: targetDay, calendar: calendar)
        let byID = Dictionary(models.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for move in moves {
            byID[move.taskID]?.dueDate = move.newDueDate
            byID[move.taskID]?.updatedAt = Date()
        }
        if !moves.isEmpty { try changes.commit(.tasks) }
        return moves.count
    }

    /// User-initiated deletion from the UI (after the UI's own confirmation).
    public func delete(_ task: TaskItem) throws {
        setWindowStart(nil, for: task)
        context.delete(task)
        try changes.commit(.tasks)
    }

    // MARK: Lists

    @discardableResult
    public func createList(name: String, colorHex: String?) throws -> TaskList {
        let list = TaskList(name: name.trimmingCharacters(in: .whitespaces), colorHex: colorHex, sortOrder: lists().count)
        context.insert(list)
        try changes.commit(.tasks)
        return list
    }

    /// Deletes a list; its tasks move to the Inbox (no list), they are not deleted.
    public func deleteList(_ list: TaskList) throws {
        for task in list.tasks ?? [] { task.list = nil }
        context.delete(list)
        try changes.commit(.tasks)
    }

    func list(named name: String, createIfMissing: Bool) -> TaskList? {
        if let existing = lists().first(where: { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            return existing
        }
        guard createIfMissing else { return nil }
        let list = TaskList(name: name, sortOrder: lists().count)
        context.insert(list)
        return list
    }

    private func normalizedTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#")) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}
