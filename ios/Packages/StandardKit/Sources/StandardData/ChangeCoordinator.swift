import Foundation
import Observation
import SwiftData
import StandardCore

/// What changed, so side effects run only where they are needed.
public enum DataDomain: String, CaseIterable, Sendable {
    case tasks, events, plans, habits, journal, collector, knowledge, goals, focus, custom, freeTime, claude, profile

    /// The Claude module whose mirror must be refreshed after a change.
    public var aiModule: AIModule? {
        switch self {
        case .tasks: .tasks
        case .events: .calendar
        case .plans: .planner
        case .habits: .habits
        case .journal: .journal
        case .collector: .collector
        case .knowledge: .knowledge
        case .goals: .goals
        case .focus: .focus
        case .custom: .custom
        case .freeTime: .freeTime
        case .claude, .profile: nil
        }
    }
}

/// Single place every write goes through (docs/ARCHITECTURE.md §3.1):
/// save the context → notify observers (widget snapshot, notifications, Claude mirror).
/// A failed save is reported in `lastError` and rethrown — never swallowed.
@MainActor
@Observable
public final class ChangeCoordinator {
    public typealias Observer = @MainActor (Set<DataDomain>) -> Void

    public let context: ModelContext
    /// Increments after every successful commit; views can use it to refresh derived data.
    public private(set) var revision = 0
    public private(set) var lastError: String?

    @ObservationIgnored private var observers: [Observer] = []

    public init(context: ModelContext) {
        self.context = context
    }

    public func addObserver(_ observer: @escaping Observer) {
        observers.append(observer)
    }

    /// Saves pending changes and runs the observers.
    public func commit(_ domains: Set<DataDomain>) throws {
        do {
            if context.hasChanges { try context.save() }
            lastError = nil
        } catch {
            lastError = "Your change could not be saved: \(error.localizedDescription)"
            throw error
        }
        revision += 1
        for observer in observers { observer(domains) }
    }

    public func commit(_ domain: DataDomain) throws {
        try commit([domain])
    }

    /// Discards unsaved changes (used when an editor is cancelled after mutating a model).
    public func rollback() {
        context.rollback()
    }

    public func clearError() { lastError = nil }
}
