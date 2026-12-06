import Foundation

public enum GoalHorizon: String, Codable, CaseIterable, Sendable { case short, long }

public enum GoalProgressMode: String, Codable, CaseIterable, Sendable {
    /// Completed milestones / all milestones.
    case milestones
    /// Completed linked tasks / all linked tasks.
    case tasks
    /// A value the user sets (0…1).
    case manual
}

public struct GoalSnapshot: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var title: String
    public var horizon: GoalHorizon
    public var category: String?
    public var deadline: Date?
    public var createdAt: Date
    public var completedAt: Date?
    public var progressMode: GoalProgressMode
    public var manualProgress: Double
    public var milestonesTotal: Int
    public var milestonesCompleted: Int
    public var linkedTasksTotal: Int
    public var linkedTasksCompleted: Int

    public init(id: UUID = UUID(), title: String, horizon: GoalHorizon = .short, category: String? = nil,
                deadline: Date? = nil, createdAt: Date, completedAt: Date? = nil,
                progressMode: GoalProgressMode = .milestones, manualProgress: Double = 0,
                milestonesTotal: Int = 0, milestonesCompleted: Int = 0,
                linkedTasksTotal: Int = 0, linkedTasksCompleted: Int = 0) {
        self.id = id
        self.title = title
        self.horizon = horizon
        self.category = category
        self.deadline = deadline
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.progressMode = progressMode
        self.manualProgress = manualProgress
        self.milestonesTotal = milestonesTotal
        self.milestonesCompleted = milestonesCompleted
        self.linkedTasksTotal = linkedTasksTotal
        self.linkedTasksCompleted = linkedTasksCompleted
    }

    /// Progress 0…1. A completed goal is always 1.
    public var progress: Double {
        if completedAt != nil { return 1 }
        switch progressMode {
        case .milestones:
            return milestonesTotal == 0 ? 0 : Double(milestonesCompleted) / Double(milestonesTotal)
        case .tasks:
            return linkedTasksTotal == 0 ? 0 : Double(linkedTasksCompleted) / Double(linkedTasksTotal)
        case .manual:
            return min(1, max(0, manualProgress))
        }
    }

    public enum Pace: String, Codable, Sendable { case completed, noDeadline, onTrack, behind, pastDeadline }

    /// Gentle pace indicator: compares progress to the share of time elapsed.
    /// "behind" only when progress trails elapsed time by more than 15 points.
    public func pace(now: Date) -> Pace {
        if completedAt != nil { return .completed }
        guard let deadline else { return .noDeadline }
        if now > deadline { return .pastDeadline }
        let total = deadline.timeIntervalSince(createdAt)
        guard total > 0 else { return .onTrack }
        let elapsed = min(1, max(0, now.timeIntervalSince(createdAt) / total))
        return progress + 0.15 >= elapsed ? .onTrack : .behind
    }
}
