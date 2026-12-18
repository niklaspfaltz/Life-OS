import Foundation
import SwiftData
import StandardCore

/// Audit log of Claude actions and deletion requests awaiting the user's decision.
@MainActor
public final class ClaudeActivityRepository {
    private let changes: ChangeCoordinator
    private let resolver: EntityResolver
    private var context: ModelContext { changes.context }

    public init(changes: ChangeCoordinator, resolver: EntityResolver) {
        self.changes = changes
        self.resolver = resolver
    }

    // MARK: Audit log

    @discardableResult
    public func log(source: AIActionLog.Source, toolName: String, module: AIModule?, access: AIAccess?,
                    status: AIActionLog.Status, summary: String, entityRef: String? = nil, clientName: String) -> AIActionLog {
        let entry = AIActionLog(source: source, toolName: toolName, module: module, access: access, status: status,
                                summary: summary, clientName: clientName)
        entry.entityRef = entityRef
        context.insert(entry)
        try? changes.commit(.claude)
        return entry
    }

    public func recentLogs(limit: Int = 200) -> [AIActionLog] {
        var descriptor = FetchDescriptor<AIActionLog>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Removes log entries older than `days` (Settings → Claude → Activity).
    public func pruneLogs(olderThan days: Int, now: Date = Date()) throws {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let old = (try? context.fetch(FetchDescriptor<AIActionLog>(predicate: #Predicate { $0.timestamp < cutoff }))) ?? []
        for entry in old { context.delete(entry) }
        if !old.isEmpty { try changes.commit(.claude) }
    }

    public func clearLogs() throws {
        for entry in recentLogs(limit: 100_000) { context.delete(entry) }
        try changes.commit(.claude)
    }

    // MARK: Pending deletions

    public func pendingDeletions() -> [PendingDeletion] {
        let pending = PendingDeletion.Status.pending.rawValue
        return (try? context.fetch(FetchDescriptor<PendingDeletion>(predicate: #Predicate { $0.statusRaw == pending },
                                                                     sortBy: [SortDescriptor(\.requestedAt, order: .reverse)]))) ?? []
    }

    /// Records Claude's deletion request. Nothing is deleted here.
    @discardableResult
    public func requestDeletion(_ request: DeletionRequest, source: AIActionLog.Source, clientName: String,
                                remoteCommandID: String? = nil) throws -> PendingDeletion {
        let refString = "\(request.entityType):\(request.id)"
        guard let ref = EntityRef(string: refString), let title = resolver.title(of: ref) else {
            throw ToolWriteError("The item to delete was not found.")
        }
        if let existing = pendingDeletions().first(where: { $0.entityRef == ref.stringValue }) {
            if existing.remoteCommandID == nil { existing.remoteCommandID = remoteCommandID }
            return existing
        }
        let pending = PendingDeletion(entityRef: ref.stringValue, entityTitle: title, source: source, clientName: clientName,
                                      reason: request.reason)
        pending.remoteCommandID = remoteCommandID
        context.insert(pending)
        log(source: source, toolName: "request_deletion", module: resolver.module(of: ref.kind), access: .delete,
            status: .pendingDeletion, summary: "Asked to delete “\(title)”", entityRef: ref.stringValue, clientName: clientName)
        try changes.commit(.claude)
        return pending
    }

    /// The user approved: delete the entity now.
    public func approve(_ pending: PendingDeletion) throws {
        guard pending.status == .pending else { return }
        if let ref = EntityRef(string: pending.entityRef) {
            try resolver.delete(ref)
        }
        pending.status = .approved
        pending.resolvedAt = Date()
        log(source: pending.source, toolName: "request_deletion", module: EntityRef(string: pending.entityRef).flatMap { resolver.module(of: $0.kind) },
            access: .delete, status: .approved, summary: "Deleted “\(pending.entityTitle)” after your approval",
            entityRef: pending.entityRef, clientName: pending.clientName)
        try changes.commit(.claude)
    }

    public func reject(_ pending: PendingDeletion) throws {
        guard pending.status == .pending else { return }
        pending.status = .rejected
        pending.resolvedAt = Date()
        log(source: pending.source, toolName: "request_deletion", module: EntityRef(string: pending.entityRef).flatMap { resolver.module(of: $0.kind) },
            access: .delete, status: .rejected, summary: "Kept “\(pending.entityTitle)”", entityRef: pending.entityRef,
            clientName: pending.clientName)
        try changes.commit(.claude)
    }
}

extension PendingDeletion {
    public var source: AIActionLog.Source { AIActionLog.Source(rawValue: sourceRaw) ?? .external }
}

/// Finds and deletes any entity by reference. Used for approved deletion requests.
@MainActor
public final class EntityResolver {
    private let changes: ChangeCoordinator
    private var context: ModelContext { changes.context }

    public init(changes: ChangeCoordinator) {
        self.changes = changes
    }

    public func module(of kind: EntityKind) -> AIModule? {
        switch kind {
        case .task, .subtask, .taskList: .tasks
        case .event, .externalEvent: .calendar
        case .dailyPlan, .timeBlock, .dayContext, .planningProfile: .planner
        case .habit: .habits
        case .journalEntry: .journal
        case .collectionItem, .collection: .collector
        case .note: .knowledge
        case .goal, .milestone: .goals
        case .focusSession: .focus
        case .customModule, .customEntry: .custom
        case .healthDay: .health
        case .periodSummary: .insights
        case .appLayout: .appearance
        case .freeTimeEntry, .freeTimeProfile, .freeTimeDay: .freeTime
        case .mailMailbox, .mailWaiting, .mailDraft: .mail
        }
    }

    public func title(of ref: EntityRef) -> String? {
        switch ref.kind {
        case .task: first(TaskItem.self, ref.id)?.title
        case .subtask: first(Subtask.self, ref.id)?.title
        case .taskList: first(TaskList.self, ref.id)?.name
        case .event: first(StandardEvent.self, ref.id)?.title
        case .dailyPlan: first(DailyPlan.self, ref.id).map { "Plan for \($0.day.formatted(date: .abbreviated, time: .omitted))" }
        case .timeBlock: first(TimeBlock.self, ref.id)?.title
        case .habit: first(Habit.self, ref.id)?.name
        case .journalEntry: first(JournalEntry.self, ref.id).map { $0.title.isEmpty ? "Journal entry of \($0.day.formatted(date: .abbreviated, time: .omitted))" : $0.title }
        case .collectionItem: first(CollectorItem.self, ref.id)?.name
        case .collection: first(CollectorCollection.self, ref.id)?.name
        case .note: first(KnowledgeNote.self, ref.id)?.title
        case .goal: first(Goal.self, ref.id)?.title
        case .milestone: first(GoalMilestone.self, ref.id)?.title
        case .focusSession: first(FocusSession.self, ref.id).map { "Focus session of \($0.startedAt.formatted(date: .abbreviated, time: .shortened))" }
        case .customModule: first(CustomModule.self, ref.id)?.definition.name
        case .customEntry: first(CustomEntry.self, ref.id).map {
            "\($0.module?.definition.name ?? "Module") entry of \($0.date.formatted(date: .abbreviated, time: .shortened))"
        }
        case .appLayout: "Look and layout"
        case .planningProfile: "Day planning"
        case .freeTimeEntry: first(FreeTimeEntry.self, ref.id).map { "\($0.activity) on \($0.day.formatted(date: .abbreviated, time: .omitted))" }
        case .freeTimeProfile: "Free time ratings"
        case .externalEvent, .healthDay, .periodSummary, .dayContext, .freeTimeDay, .mailMailbox, .mailWaiting, .mailDraft: nil
        }
    }

    /// Deletes the entity (relationships cascade as declared in the models). Apple Calendar
    /// events, health data and summaries cannot be deleted through STANDARD.
    public func delete(_ ref: EntityRef) throws {
        let model: (any PersistentModel)?
        switch ref.kind {
        case .task: model = first(TaskItem.self, ref.id)
        case .subtask: model = first(Subtask.self, ref.id)
        case .taskList:
            let list = first(TaskList.self, ref.id)
            for task in list?.tasks ?? [] { task.list = nil }
            model = list
        case .event: model = first(StandardEvent.self, ref.id)
        case .dailyPlan: model = first(DailyPlan.self, ref.id)
        case .timeBlock: model = first(TimeBlock.self, ref.id)
        case .habit: model = first(Habit.self, ref.id)
        case .journalEntry: model = first(JournalEntry.self, ref.id)
        case .collectionItem: model = first(CollectorItem.self, ref.id)
        case .collection: model = first(CollectorCollection.self, ref.id)
        case .note: model = first(KnowledgeNote.self, ref.id)
        case .goal: model = first(Goal.self, ref.id)
        case .milestone: model = first(GoalMilestone.self, ref.id)
        case .focusSession: model = first(FocusSession.self, ref.id)
        case .customModule: model = first(CustomModule.self, ref.id)
        case .customEntry: model = first(CustomEntry.self, ref.id)
        case .freeTimeEntry: model = first(FreeTimeEntry.self, ref.id)
        case .externalEvent, .healthDay, .periodSummary, .appLayout, .dayContext, .planningProfile, .freeTimeProfile, .freeTimeDay,
             .mailMailbox, .mailWaiting, .mailDraft:
            throw ToolWriteError("This item cannot be deleted from Life OS.")
        }
        guard let model else { throw ToolWriteError("The item no longer exists.") }
        if ref.kind == .note {
            // A note's handwriting goes with it.
            let noteID = ref.id
            let drawings = (try? context.fetch(FetchDescriptor<NoteDrawing>(predicate: #Predicate { $0.noteID == noteID }))) ?? []
            for drawing in drawings { context.delete(drawing) }
        }
        context.delete(model)
        let domain: DataDomain = switch ref.kind {
        case .task, .subtask, .taskList: .tasks
        case .event, .externalEvent: .events
        case .dailyPlan, .timeBlock: .plans
        case .habit: .habits
        case .journalEntry: .journal
        case .collectionItem, .collection: .collector
        case .note: .knowledge
        case .goal, .milestone: .goals
        case .focusSession: .focus
        case .customModule, .customEntry: .custom
        case .freeTimeEntry: .freeTime
        case .healthDay, .periodSummary, .appLayout, .dayContext, .planningProfile, .freeTimeProfile, .freeTimeDay,
             .mailMailbox, .mailWaiting, .mailDraft: .profile
        }
        try changes.commit(domain)
    }

    private func first<T: IdentifiedModel>(_ type: T.Type, _ id: UUID) -> T? {
        var descriptor = FetchDescriptor<T>(predicate: T.predicate(id: id))
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}

/// Models with a UUID `id`, so lookups can be written once.
public protocol IdentifiedModel: PersistentModel {
    static func predicate(id: UUID) -> Predicate<Self>
}

extension TaskItem: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<TaskItem> { #Predicate { $0.id == id } } }
extension Subtask: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<Subtask> { #Predicate { $0.id == id } } }
extension TaskList: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<TaskList> { #Predicate { $0.id == id } } }
extension StandardEvent: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<StandardEvent> { #Predicate { $0.id == id } } }
extension DailyPlan: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<DailyPlan> { #Predicate { $0.id == id } } }
extension TimeBlock: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<TimeBlock> { #Predicate { $0.id == id } } }
extension Habit: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<Habit> { #Predicate { $0.id == id } } }
extension JournalEntry: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<JournalEntry> { #Predicate { $0.id == id } } }
extension CollectorItem: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<CollectorItem> { #Predicate { $0.id == id } } }
extension CollectorCollection: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<CollectorCollection> { #Predicate { $0.id == id } } }
extension KnowledgeNote: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<KnowledgeNote> { #Predicate { $0.id == id } } }
extension Goal: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<Goal> { #Predicate { $0.id == id } } }
extension GoalMilestone: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<GoalMilestone> { #Predicate { $0.id == id } } }
extension FocusSession: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<FocusSession> { #Predicate { $0.id == id } } }
extension CustomModule: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<CustomModule> { #Predicate { $0.id == id } } }
extension CustomEntry: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<CustomEntry> { #Predicate { $0.id == id } } }
extension FreeTimeEntry: IdentifiedModel { public static func predicate(id: UUID) -> Predicate<FreeTimeEntry> { #Predicate { $0.id == id } } }
