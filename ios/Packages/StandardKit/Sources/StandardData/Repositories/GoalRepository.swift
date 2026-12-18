import Foundation
import SwiftData
import StandardCore

@MainActor
public final class GoalRepository {
    private let changes: ChangeCoordinator
    private var context: ModelContext { changes.context }

    public init(changes: ChangeCoordinator) {
        self.changes = changes
    }

    public func goal(id: UUID) -> Goal? {
        var descriptor = FetchDescriptor<Goal>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    public func goals(includeArchived: Bool = false) -> [Goal] {
        let all = (try? context.fetch(FetchDescriptor<Goal>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        return includeArchived ? all : all.filter { !$0.isArchived }
    }

    public func activeGoals() -> [Goal] {
        goals().filter { $0.completedAt == nil }
    }

    @discardableResult
    public func create(_ draft: GoalDraft, id: UUID? = nil, category: String? = nil,
                       progressMode: GoalProgressMode = .milestones) throws -> Goal {
        let goal = Goal(title: draft.title.trimmingCharacters(in: .whitespaces), horizon: draft.horizon)
        if let id { goal.id = id }
        goal.details = draft.details ?? ""
        goal.deadline = draft.deadline
        goal.category = category
        goal.progressMode = draft.milestones.isEmpty && progressMode == .milestones ? .manual : progressMode
        context.insert(goal)
        for (index, title) in draft.milestones.enumerated() where !title.trimmingCharacters(in: .whitespaces).isEmpty {
            let milestone = GoalMilestone(title: title, sortOrder: index)
            milestone.goal = goal
            context.insert(milestone)
        }
        try changes.commit(.goals)
        return goal
    }

    /// Applies Claude's update_goal. Progress is recorded as a check-in so history is kept.
    public func apply(_ patch: GoalPatch, to goal: Goal) throws {
        if let title = patch.title { goal.title = title }
        if let details = patch.details { goal.details = details }
        if let deadline = patch.deadline { goal.deadline = deadline }
        if let progress = patch.progress {
            goal.progressMode = .manual
            goal.manualProgress = min(max(progress, 0), 1)
            let checkIn = GoalCheckIn(progress: goal.manualProgress, note: "")
            checkIn.goal = goal
            context.insert(checkIn)
        }
        if let milestoneID = patch.completeMilestoneID {
            guard let milestone = (goal.milestones ?? []).first(where: { $0.id.uuidString.caseInsensitiveCompare(milestoneID) == .orderedSame }) else {
                throw ToolWriteError("Milestone not found on this goal.")
            }
            milestone.isCompleted = true
            milestone.completedAt = Date()
        }
        goal.updatedAt = Date()
        try changes.commit(.goals)
    }

    public func saveEdits(to goal: Goal) throws {
        goal.updatedAt = Date()
        try changes.commit(.goals)
    }

    public func addMilestone(_ title: String, due: Date?, to goal: Goal) throws {
        let milestone = GoalMilestone(title: title, sortOrder: (goal.milestones ?? []).count)
        milestone.dueDate = due
        milestone.goal = goal
        context.insert(milestone)
        goal.updatedAt = Date()
        try changes.commit(.goals)
    }

    public func toggleMilestone(_ milestone: GoalMilestone) throws {
        milestone.isCompleted.toggle()
        milestone.completedAt = milestone.isCompleted ? Date() : nil
        milestone.goal?.updatedAt = Date()
        try changes.commit(.goals)
    }

    public func deleteMilestone(_ milestone: GoalMilestone) throws {
        milestone.goal?.updatedAt = Date()
        context.delete(milestone)
        try changes.commit(.goals)
    }

    public func checkIn(_ goal: Goal, progress: Double?, note: String) throws {
        let value = progress.map { min(max($0, 0), 1) } ?? goal.snapshot.progress
        let checkIn = GoalCheckIn(progress: value, note: note)
        checkIn.goal = goal
        context.insert(checkIn)
        if progress != nil, goal.progressMode == .manual { goal.manualProgress = value }
        goal.updatedAt = Date()
        try changes.commit(.goals)
    }

    public func link(_ task: TaskItem, to goal: Goal?) throws {
        task.goal = goal
        task.updatedAt = Date()
        try changes.commit([.goals, .tasks])
    }

    public func setCompleted(_ goal: Goal, _ completed: Bool) throws {
        goal.completedAt = completed ? Date() : nil
        goal.updatedAt = Date()
        try changes.commit(.goals)
    }

    public func setArchived(_ goal: Goal, _ archived: Bool) throws {
        goal.isArchived = archived
        goal.updatedAt = Date()
        try changes.commit(.goals)
    }

    public func delete(_ goal: Goal) throws {
        context.delete(goal)
        try changes.commit(.goals)
    }
}

@MainActor
public final class FocusRepository {
    private let changes: ChangeCoordinator
    private var context: ModelContext { changes.context }

    public init(changes: ChangeCoordinator) {
        self.changes = changes
    }

    public func sessions(in range: DateInterval? = nil) -> [FocusSession] {
        let all = (try? context.fetch(FetchDescriptor<FocusSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))) ?? []
        guard let range else { return all }
        return all.filter { $0.startedAt < range.end && $0.endedAt > range.start }
    }

    /// Records a finished timer. Sessions shorter than a minute of focus are not kept.
    @discardableResult
    public func record(_ state: FocusTimerState, endedAt: Date) throws -> FocusSession? {
        let focused = state.focusedSeconds(now: endedAt)
        guard let started = state.sessionStartedAt, focused >= 60 else { return nil }
        let session = FocusSession(startedAt: started, endedAt: endedAt)
        session.focusedSeconds = focused
        let cycles = state.configuration.mode == .pomodoro ? state.configuration.totalCycles : 1
        session.plannedSeconds = state.configuration.duration(of: .focus) * Double(cycles)
        session.mode = state.configuration.mode
        session.category = state.category
        session.label = state.label
        session.taskID = state.taskID
        session.wasCompleted = state.status == .finished && focused >= session.plannedSeconds - 1
        context.insert(session)
        try changes.commit(.focus)
        return session
    }

    public func delete(_ session: FocusSession) throws {
        context.delete(session)
        try changes.commit(.focus)
    }
}

extension FocusSession {
    public var mode: FocusConfiguration.Mode {
        get { FocusConfiguration.Mode(rawValue: modeRaw) ?? .timer }
        set { modeRaw = newValue.rawValue }
    }
}
