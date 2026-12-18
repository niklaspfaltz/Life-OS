import Foundation
import Observation
import SwiftData
import StandardCore
import StandardShared

/// All repositories over one `ModelContext`, injected into the SwiftUI environment.
@MainActor
@Observable
public final class DataStore {
    public let container: ModelContainer
    public let storageMode: StorageMode
    public let changes: ChangeCoordinator
    public let tasks: TaskRepository
    public let planner: PlannerRepository
    public let habits: HabitRepository
    public let journal: JournalRepository
    public let collector: CollectorRepository
    public let knowledge: KnowledgeRepository
    public let goals: GoalRepository
    public let focus: FocusRepository
    public let custom: CustomModuleRepository
    public let freeTime: FreeTimeRepository
    public let resolver: EntityResolver
    public let claude: ClaudeActivityRepository
    public let exporter: RecordExporter
    public let snapshots: WidgetSnapshotBuilder

    public var context: ModelContext { changes.context }

    public init(container: ModelContainer, storageMode: StorageMode, calendar: Calendar = .current) {
        self.container = container
        self.storageMode = storageMode
        let changes = ChangeCoordinator(context: container.mainContext)
        self.changes = changes
        tasks = TaskRepository(changes: changes, calendar: calendar)
        planner = PlannerRepository(changes: changes, calendar: calendar)
        habits = HabitRepository(changes: changes, calendar: calendar)
        journal = JournalRepository(changes: changes, calendar: calendar)
        collector = CollectorRepository(changes: changes)
        knowledge = KnowledgeRepository(changes: changes)
        goals = GoalRepository(changes: changes)
        focus = FocusRepository(changes: changes)
        custom = CustomModuleRepository(changes: changes, calendar: calendar)
        freeTime = FreeTimeRepository(changes: changes, calendar: calendar)
        let resolver = EntityResolver(changes: changes)
        self.resolver = resolver
        claude = ClaudeActivityRepository(changes: changes, resolver: resolver)
        exporter = RecordExporter(context: container.mainContext, calendar: calendar)
        snapshots = WidgetSnapshotBuilder(context: container.mainContext, calendar: calendar)
    }

    /// An empty in-memory store for previews and tests.
    public static func inMemory() throws -> DataStore {
        let (container, mode) = try StandardContainer.make(cloudSync: false, inMemory: true)
        return DataStore(container: container, storageMode: mode)
    }

    /// Housekeeping after launch: default categories and CloudKit duplicate clean-up.
    public func prepare() {
        try? SeedData.ensureDefaults(in: context)
        try? habits.normalizeCompletions()
    }

    /// Erases every record (Settings → Delete all data). With iCloud sync on, the deletions
    /// propagate to the user's other devices.
    public func deleteAllData() throws {
        for type in StandardSchema.models {
            try context.delete(model: type)
        }
        try changes.commit(Set(DataDomain.allCases))
    }
}

/// Applies the actions widgets queued in the App Group (docs/ARCHITECTURE.md §5.4).
@MainActor
public final class IntentActionProcessor {
    private let store: DataStore
    private let shared: SharedStore

    public init(store: DataStore, shared: SharedStore = .shared) {
        self.store = store
        self.shared = shared
    }

    /// Returns the focus actions so the caller (the focus controller) can apply them.
    @discardableResult
    public func drain() -> [WidgetIntentAction] {
        var focusActions: [WidgetIntentAction] = []
        for action in shared.drainActions() {
            switch action.kind {
            case .completeTask(let id):
                if let task = store.tasks.task(id: id) { _ = try? store.tasks.setCompleted(task, true, at: action.createdAt) }
            case .toggleHabit(let id):
                if let habit = store.habits.habit(id: id) { _ = try? store.habits.toggle(habit, on: action.day) }
            case .startFocus, .stopFocus:
                focusActions.append(action)
            }
        }
        return focusActions
    }
}
