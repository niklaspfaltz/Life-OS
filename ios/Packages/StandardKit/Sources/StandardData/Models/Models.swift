import Foundation
import SwiftData
import StandardCore

// CloudKit rules (docs/ARCHITECTURE.md §5.2): every attribute optional or defaulted, every
// relationship optional with an inverse, no unique constraints, enums stored as raw values,
// images as external storage. See docs/DATA_MODEL.md for the entity list.

@Model public final class UserProfile {
    public var id: UUID = UUID()
    public var displayName: String = ""
    public var createdAt: Date = Date()
    public init(displayName: String) { self.displayName = displayName }
}

@Model public final class TaskList {
    public var id: UUID = UUID()
    public var name: String = ""
    public var colorHex: String?
    public var symbol: String = "list.bullet"
    public var sortOrder: Int = 0
    public var createdAt: Date = Date()
    @Relationship(deleteRule: .nullify, inverse: \TaskItem.list) public var tasks: [TaskItem]? = []

    public init(name: String, colorHex: String? = nil, sortOrder: Int = 0) {
        self.name = name
        self.colorHex = colorHex
        self.sortOrder = sortOrder
    }
}

@Model public final class TaskItem {
    public var id: UUID = UUID()
    public var title: String = ""
    public var notes: String = ""
    public var priorityRaw: Int = 0
    public var dueDate: Date?
    public var dueHasTime: Bool = false
    public var scheduledStart: Date?
    public var estimatedMinutes: Int?
    public var isCompleted: Bool = false
    public var completedAt: Date?
    public var recurrenceRuleRaw: String?
    public var tags: [String] = []
    public var category: String?
    public var reminderOffsetMinutes: Int?
    public var sortOrder: Int = 0
    public var isFlexible: Bool = false
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    public var list: TaskList?
    @Relationship(deleteRule: .cascade, inverse: \Subtask.task) public var subtasks: [Subtask]? = []
    public var goal: Goal?

    public init(title: String) { self.title = title }

    public var priority: TaskPriority {
        get { TaskPriority(rawValue: priorityRaw) ?? .none }
        set { priorityRaw = newValue.rawValue }
    }

    public var recurrence: RecurrenceRule? {
        get { RecurrenceRule(rawValue: recurrenceRuleRaw) }
        set { recurrenceRuleRaw = newValue?.rawValue }
    }

    public var sortedSubtasks: [Subtask] { (subtasks ?? []).sorted { $0.sortOrder < $1.sortOrder } }

    public var snapshot: TaskSnapshot {
        let subs = subtasks ?? []
        return TaskSnapshot(id: id, title: title, notes: notes, priority: priority, dueDate: dueDate, dueHasTime: dueHasTime,
                            scheduledStart: scheduledStart, estimatedMinutes: estimatedMinutes, isCompleted: isCompleted,
                            completedAt: completedAt, tags: tags, listID: list?.id, listName: list?.name, goalID: goal?.id,
                            createdAt: createdAt, isFlexible: isFlexible, recurrence: recurrence,
                            subtaskCount: subs.count, completedSubtaskCount: subs.filter(\.isCompleted).count)
    }
}

@Model public final class Subtask {
    public var id: UUID = UUID()
    public var title: String = ""
    public var isCompleted: Bool = false
    public var sortOrder: Int = 0
    public var task: TaskItem?
    public init(title: String, sortOrder: Int) {
        self.title = title
        self.sortOrder = sortOrder
    }
}

@Model public final class StandardEvent {
    public var id: UUID = UUID()
    public var title: String = ""
    public var start: Date = Date()
    public var end: Date = Date()
    public var isAllDay: Bool = false
    public var location: String?
    public var notes: String?
    public var category: String?
    public var colorHex: String?
    public var recurrenceRuleRaw: String?
    public var reminderMinutes: Int?
    public var timeZoneIdentifier: String?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(title: String, start: Date, end: Date, isAllDay: Bool = false) {
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
    }

    public var recurrence: RecurrenceRule? {
        get { RecurrenceRule(rawValue: recurrenceRuleRaw) }
        set { recurrenceRuleRaw = newValue?.rawValue }
    }

    /// Occurrences overlapping `range` as agenda events (recurring events are expanded).
    public func occurrences(in range: DateInterval, calendar: Calendar) -> [AgendaEvent] {
        let duration = end.timeIntervalSince(start)
        let starts: [Date]
        if let rule = recurrence {
            let widened = DateInterval(start: range.start.addingTimeInterval(-duration), end: range.end)
            starts = rule.occurrences(from: start, in: widened, calendar: calendar)
        } else {
            starts = [start]
        }
        return starts.compactMap { occurrence in
            let occurrenceEnd = occurrence.addingTimeInterval(duration)
            guard occurrence < range.end, occurrenceEnd > range.start || (duration == 0 && occurrence >= range.start) else { return nil }
            let isFirst = occurrence == start
            return AgendaEvent(id: isFirst ? id.uuidString : "\(id.uuidString)@\(Int(occurrence.timeIntervalSince1970))",
                               title: title, start: occurrence, end: occurrenceEnd, isAllDay: isAllDay, location: location,
                               notes: notes, calendarName: "Life OS", colorHex: colorHex, source: .standard,
                               isEditable: true, isRecurring: recurrence != nil)
        }
    }
}

/// Link between an Apple Calendar event and STANDARD data — never a copy of the event.
@Model public final class CalendarEventReference {
    public var id: UUID = UUID()
    public var eventIdentifier: String = ""
    public var externalIdentifier: String?
    public var calendarIdentifier: String?
    public var occurrenceDate: Date?
    public var linkedEntityRefs: [String] = []
    public init(eventIdentifier: String) { self.eventIdentifier = eventIdentifier }
}

@Model public final class DailyPlan {
    public var id: UUID = UUID()
    public var day: Date = Date()
    public var notes: String = ""
    public var sourceRaw: String = "manual"
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    @Relationship(deleteRule: .cascade, inverse: \TimeBlock.plan) public var blocks: [TimeBlock]? = []

    public init(day: Date) { self.day = day }

    public var sortedBlocks: [TimeBlock] { (blocks ?? []).sorted { $0.start < $1.start } }
    public var plannedBlocks: [PlannedBlock] {
        sortedBlocks.map { PlannedBlock(id: $0.id, title: $0.title, interval: DateInterval(start: $0.start, end: max($0.start, $0.end)),
                                        kind: $0.kind, taskID: $0.taskID) }
    }
}

@Model public final class TimeBlock {
    public var id: UUID = UUID()
    public var title: String = ""
    public var start: Date = Date()
    public var end: Date = Date()
    public var kindRaw: String = TimeBlockKind.task.rawValue
    public var taskID: UUID?
    public var colorHex: String?
    public var isLocked: Bool = false
    public var plan: DailyPlan?

    public init(title: String, start: Date, end: Date, kind: TimeBlockKind, taskID: UUID? = nil) {
        self.title = title
        self.start = start
        self.end = end
        self.kindRaw = kind.rawValue
        self.taskID = taskID
    }

    public var kind: TimeBlockKind {
        get { TimeBlockKind(rawValue: kindRaw) ?? .task }
        set { kindRaw = newValue.rawValue }
    }
}

@Model public final class Habit {
    public var id: UUID = UUID()
    public var name: String = ""
    public var symbol: String = "circle.dashed"
    public var colorHex: String?
    public var scheduleRaw: String = HabitSchedule.daily.rawValue
    public var routineRaw: String = HabitRoutine.anytime.rawValue
    public var category: String?
    public var reminderMinutesAfterMidnight: Int?
    public var isArchived: Bool = false
    public var sortOrder: Int = 0
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    @Relationship(deleteRule: .cascade, inverse: \HabitCompletion.habit) public var completions: [HabitCompletion]? = []

    public init(name: String, schedule: HabitSchedule = .daily, routine: HabitRoutine = .anytime) {
        self.name = name
        self.scheduleRaw = schedule.rawValue
        self.routineRaw = routine.rawValue
    }

    public var schedule: HabitSchedule {
        get { HabitSchedule(rawValue: scheduleRaw) }
        set { scheduleRaw = newValue.rawValue }
    }

    public var routine: HabitRoutine {
        get { HabitRoutine(rawValue: routineRaw) ?? .anytime }
        set { routineRaw = newValue.rawValue }
    }

    public var snapshot: HabitSnapshot {
        HabitSnapshot(id: id, name: name, schedule: schedule, routine: routine, createdAt: createdAt, isArchived: isArchived,
                      completionDays: (completions ?? []).map(\.day))
    }

    public func isDone(on day: Date, calendar: Calendar) -> Bool {
        (completions ?? []).contains { calendar.isDate($0.day, inSameDayAs: day) }
    }
}

@Model public final class HabitCompletion {
    public var id: UUID = UUID()
    /// Start of the calendar day the habit was done on.
    public var day: Date = Date()
    public var completedAt: Date = Date()
    public var note: String?
    public var habit: Habit?
    public init(day: Date) { self.day = day }
}

@Model public final class JournalEntry {
    public var id: UUID = UUID()
    public var day: Date = Date()
    public var title: String = ""
    public var body: String = ""
    public var moodRaw: Int?
    public var gratitude: [String] = []
    public var reflection: String = ""
    public var tags: [String] = []
    public var linkedRefs: [String] = []
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    @Relationship(deleteRule: .cascade, inverse: \JournalPhoto.entry) public var photos: [JournalPhoto]? = []

    public init(day: Date) { self.day = day }

    public var mood: Mood? {
        get { moodRaw.flatMap(Mood.init(rawValue:)) }
        set { moodRaw = newValue?.rawValue }
    }

    public var snapshot: JournalEntrySnapshot {
        JournalEntrySnapshot(id: id, day: day, title: title, body: body, mood: mood, gratitude: gratitude, tags: tags, createdAt: createdAt)
    }
}

@Model public final class JournalPhoto {
    public var id: UUID = UUID()
    @Attribute(.externalStorage) public var imageData: Data?
    public var caption: String = ""
    public var createdAt: Date = Date()
    public var entry: JournalEntry?
    public init(imageData: Data) { self.imageData = imageData }
}

@Model public final class CollectorCategory {
    public var id: UUID = UUID()
    public var name: String = ""
    public var symbol: String = "shippingbox"
    public var isBuiltIn: Bool = false
    public var sortOrder: Int = 0
    @Relationship(deleteRule: .nullify, inverse: \CollectorItem.category) public var items: [CollectorItem]? = []
    public init(name: String, symbol: String, isBuiltIn: Bool, sortOrder: Int) {
        self.name = name
        self.symbol = symbol
        self.isBuiltIn = isBuiltIn
        self.sortOrder = sortOrder
    }
}

@Model public final class CollectorItem {
    public var id: UUID = UUID()
    public var name: String = ""
    public var brand: String?
    public var model: String?
    public var purchaseDate: Date?
    public var purchasePriceMinorUnits: Int64?
    public var currencyCode: String?
    public var rating: Int?
    public var itemDescription: String = ""
    public var notes: String = ""
    public var specificationsJSON: String?
    public var purchaseLocation: String?
    public var isWishlist: Bool = false
    public var isFavorite: Bool = false
    public var tags: [String] = []
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    public var category: CollectorCategory?
    @Relationship(deleteRule: .cascade, inverse: \CollectorPhoto.item) public var photos: [CollectorPhoto]? = []
    @Relationship(inverse: \CollectorCollection.items) public var collections: [CollectorCollection]? = []

    public init(name: String) { self.name = name }

    public var purchasePrice: MoneyAmount? {
        get {
            guard let minor = purchasePriceMinorUnits, let code = currencyCode else { return nil }
            return MoneyAmount(minorUnits: minor, currencyCode: code)
        }
        set {
            purchasePriceMinorUnits = newValue?.minorUnits
            currencyCode = newValue?.currencyCode
        }
    }

    public var coverPhoto: CollectorPhoto? { (photos ?? []).min { $0.sortOrder < $1.sortOrder } }

    public var snapshot: CollectorItemSnapshot {
        CollectorItemSnapshot(id: id, name: name, brand: brand, categoryName: category?.name ?? "Other", purchasePrice: purchasePrice,
                              purchaseDate: purchaseDate, rating: rating, isWishlist: isWishlist, isFavorite: isFavorite,
                              tags: tags, notes: notes.isEmpty ? nil : notes)
    }
}

@Model public final class CollectorPhoto {
    public var id: UUID = UUID()
    @Attribute(.externalStorage) public var imageData: Data?
    public var sortOrder: Int = 0
    public var item: CollectorItem?
    public init(imageData: Data, sortOrder: Int) {
        self.imageData = imageData
        self.sortOrder = sortOrder
    }
}

@Model public final class CollectorCollection {
    public var id: UUID = UUID()
    public var name: String = ""
    public var notes: String = ""
    public var sortOrder: Int = 0
    public var items: [CollectorItem]? = []
    public init(name: String) { self.name = name }
}

@Model public final class KnowledgeNote {
    public var id: UUID = UUID()
    public var title: String = ""
    public var body: String = ""
    public var kindRaw: String = KnowledgeKind.note.rawValue
    public var category: String?
    public var tags: [String] = []
    public var isFavorite: Bool = false
    public var source: String?
    public var author: String?
    public var linkedRefs: [String] = []
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(title: String, kind: KnowledgeKind = .note) {
        self.title = title
        self.kindRaw = kind.rawValue
    }

    public var kind: KnowledgeKind {
        get { KnowledgeKind(rawValue: kindRaw) ?? .note }
        set { kindRaw = newValue.rawValue }
    }

    public var snapshot: KnowledgeNoteSnapshot {
        KnowledgeNoteSnapshot(id: id, title: title, body: body, kind: kind, tags: tags, isFavorite: isFavorite, updatedAt: updatedAt)
    }
}

@Model public final class Goal {
    public var id: UUID = UUID()
    public var title: String = ""
    public var details: String = ""
    public var horizonRaw: String = GoalHorizon.short.rawValue
    public var category: String?
    public var deadline: Date?
    public var progressModeRaw: String = GoalProgressMode.milestones.rawValue
    public var manualProgress: Double = 0
    public var completedAt: Date?
    public var isArchived: Bool = false
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    @Relationship(deleteRule: .cascade, inverse: \GoalMilestone.goal) public var milestones: [GoalMilestone]? = []
    @Relationship(deleteRule: .cascade, inverse: \GoalCheckIn.goal) public var checkIns: [GoalCheckIn]? = []
    @Relationship(deleteRule: .nullify, inverse: \TaskItem.goal) public var tasks: [TaskItem]? = []

    public init(title: String, horizon: GoalHorizon = .short) {
        self.title = title
        self.horizonRaw = horizon.rawValue
    }

    public var horizon: GoalHorizon {
        get { GoalHorizon(rawValue: horizonRaw) ?? .short }
        set { horizonRaw = newValue.rawValue }
    }

    public var progressMode: GoalProgressMode {
        get { GoalProgressMode(rawValue: progressModeRaw) ?? .milestones }
        set { progressModeRaw = newValue.rawValue }
    }

    public var sortedMilestones: [GoalMilestone] { (milestones ?? []).sorted { $0.sortOrder < $1.sortOrder } }

    public var snapshot: GoalSnapshot {
        let ms = milestones ?? [], linked = tasks ?? []
        return GoalSnapshot(id: id, title: title, horizon: horizon, category: category, deadline: deadline, createdAt: createdAt,
                            completedAt: completedAt, progressMode: progressMode, manualProgress: manualProgress,
                            milestonesTotal: ms.count, milestonesCompleted: ms.filter(\.isCompleted).count,
                            linkedTasksTotal: linked.count, linkedTasksCompleted: linked.filter(\.isCompleted).count)
    }
}

@Model public final class GoalMilestone {
    public var id: UUID = UUID()
    public var title: String = ""
    public var dueDate: Date?
    public var isCompleted: Bool = false
    public var completedAt: Date?
    public var sortOrder: Int = 0
    public var goal: Goal?
    public init(title: String, sortOrder: Int) {
        self.title = title
        self.sortOrder = sortOrder
    }
}

@Model public final class GoalCheckIn {
    public var id: UUID = UUID()
    public var date: Date = Date()
    public var progress: Double = 0
    public var note: String = ""
    public var goal: Goal?
    public init(progress: Double, note: String) {
        self.progress = progress
        self.note = note
    }
}

@Model public final class FocusSession {
    public var id: UUID = UUID()
    public var startedAt: Date = Date()
    public var endedAt: Date = Date()
    public var plannedSeconds: Double = 0
    public var focusedSeconds: Double = 0
    public var modeRaw: String = FocusConfiguration.Mode.timer.rawValue
    public var category: String?
    public var label: String?
    public var taskID: UUID?
    public var wasCompleted: Bool = false

    public init(startedAt: Date, endedAt: Date) {
        self.startedAt = startedAt
        self.endedAt = endedAt
    }

    public var snapshot: FocusSessionSnapshot {
        FocusSessionSnapshot(id: id, startedAt: startedAt, endedAt: endedAt, focusedSeconds: focusedSeconds, category: category,
                             label: label, wasCompleted: wasCompleted)
    }
}

/// Audit trail of every action of the Claude apps the user connected.
@Model public final class AIActionLog {
    /// `inApp` marks entries from the in-app assistant of earlier versions; it is kept so
    /// those entries still read correctly.
    public enum Source: String, Sendable { case inApp, external }
    public enum Status: String, Sendable { case read, executed, proposed, approved, rejected, failed, pendingDeletion, denied }

    public var id: UUID = UUID()
    public var timestamp: Date = Date()
    public var sourceRaw: String = Source.external.rawValue
    public var toolName: String = ""
    public var moduleRaw: String?
    public var accessRaw: String?
    public var statusRaw: String = Status.executed.rawValue
    public var summary: String = ""
    public var entityRef: String?
    public var detailsJSON: String?
    public var clientName: String = "STANDARD"

    public init(source: Source, toolName: String, module: AIModule?, access: AIAccess?, status: Status, summary: String,
                clientName: String) {
        self.sourceRaw = source.rawValue
        self.toolName = toolName
        self.moduleRaw = module?.rawValue
        self.accessRaw = access?.rawValue
        self.statusRaw = status.rawValue
        self.summary = summary
        self.clientName = clientName
    }

    public var source: Source { Source(rawValue: sourceRaw) ?? .external }
    public var status: Status { Status(rawValue: statusRaw) ?? .executed }
    public var module: AIModule? { moduleRaw.flatMap(AIModule.init(rawValue:)) }
}

/// A deletion Claude asked for. Nothing is deleted until the user approves it here.
@Model public final class PendingDeletion {
    public enum Status: String, Sendable { case pending, approved, rejected }

    public var id: UUID = UUID()
    public var entityRef: String = ""
    public var entityTitle: String = ""
    public var requestedAt: Date = Date()
    public var sourceRaw: String = AIActionLog.Source.external.rawValue
    public var clientName: String = "STANDARD"
    public var reason: String?
    public var statusRaw: String = Status.pending.rawValue
    public var resolvedAt: Date?
    public var remoteCommandID: String?

    public init(entityRef: String, entityTitle: String, source: AIActionLog.Source, clientName: String, reason: String?) {
        self.entityRef = entityRef
        self.entityTitle = entityTitle
        self.sourceRaw = source.rawValue
        self.clientName = clientName
        self.reason = reason
    }

    public var status: Status {
        get { Status(rawValue: statusRaw) ?? .pending }
        set { statusRaw = newValue.rawValue }
    }
}

/// A module the user or their Claude defined (`CustomModuleDefinition`). The definition and
/// its change history are stored as JSON, so new options never need a schema migration.
@Model public final class CustomModule {
    public var id: UUID = UUID()
    public var definitionJSON: String = ""
    /// `[CustomModuleRevision]`, newest last.
    public var historyJSON: String = "[]"
    public var sortOrder: Int = 0
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    @Relationship(deleteRule: .cascade, inverse: \CustomEntry.module) public var entries: [CustomEntry]? = []

    public init(definition: CustomModuleDefinition, sortOrder: Int) {
        self.sortOrder = sortOrder
        self.definition = definition
    }

    /// A definition that cannot be read (written by a newer app version) shows as an empty module.
    public var definition: CustomModuleDefinition {
        get {
            (try? JSONDecoder().decode(CustomModuleDefinition.self, from: Data(definitionJSON.utf8)))
                ?? CustomModuleDefinition(name: "Module", fields: [])
        }
        set {
            definitionJSON = (try? String(decoding: CustomModuleCoding.encoder.encode(newValue), as: UTF8.self)) ?? definitionJSON
        }
    }

    public var history: [CustomModuleRevision] {
        get { (try? CustomModuleCoding.decoder.decode([CustomModuleRevision].self, from: Data(historyJSON.utf8))) ?? [] }
        set { historyJSON = (try? String(decoding: CustomModuleCoding.encoder.encode(newValue), as: UTF8.self)) ?? historyJSON }
    }

    public var entrySnapshots: [CustomEntrySnapshot] {
        (entries ?? []).map { $0.snapshot(moduleID: id) }
    }
}

@Model public final class CustomEntry {
    public var id: UUID = UUID()
    public var date: Date = Date()
    /// Field id → value, as JSON.
    public var valuesJSON: String = "{}"
    public var note: String = ""
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    public var module: CustomModule?

    public init(date: Date, values: [String: JSONValue], note: String) {
        self.date = date
        self.note = note
        self.values = values
    }

    public var values: [String: JSONValue] {
        get { (try? JSONDecoder().decode([String: JSONValue].self, from: Data(valuesJSON.utf8))) ?? [:] }
        set { valuesJSON = (try? String(decoding: CustomModuleCoding.encoder.encode(newValue), as: UTF8.self)) ?? valuesJSON }
    }

    public func snapshot(moduleID: UUID) -> CustomEntrySnapshot {
        CustomEntrySnapshot(id: id, moduleID: moduleID, date: date, values: values, note: note, updatedAt: updatedAt)
    }
}

enum CustomModuleCoding {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// Schema version 3: when a task's time frame starts ("between Monday and Friday"). Kept
/// beside the task by its id, so `TaskItem` stays exactly as earlier versions stored it and
/// the migration only adds an entity.
@Model public final class TaskWindow {
    public var id: UUID = UUID()
    public var taskID: UUID = UUID()
    /// Start of the time frame (a whole day).
    public var notBefore: Date = Date()
    public var updatedAt: Date = Date()

    public init(taskID: UUID, notBefore: Date) {
        self.taskID = taskID
        self.notBefore = notBefore
    }
}

public extension TaskItem {
    /// The task with its time frame's start from `windows` (task id → start).
    func snapshot(windows: [UUID: Date]) -> TaskSnapshot {
        var value = snapshot
        value.notBefore = windows[id]
        return value
    }
}

/// Schema version 4: one thing the user did in their free time on one day, and for how long
/// (the evening reflection and the Free time screen). One entry per activity and day.
@Model public final class FreeTimeEntry {
    public var id: UUID = UUID()
    /// Start of the day.
    public var day: Date = Date()
    public var activity: String = ""
    public var minutes: Int = 0
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(id: UUID = UUID(), day: Date, activity: String, minutes: Int, now: Date = Date()) {
        self.id = id
        self.day = day
        self.activity = activity
        self.minutes = minutes
        self.createdAt = now
        self.updatedAt = now
    }

    public var snapshot: FreeTimeEntrySnapshot {
        FreeTimeEntrySnapshot(id: id, day: day, activity: activity, minutes: minutes, createdAt: createdAt, updatedAt: updatedAt)
    }
}

/// Schema version 5: the handwriting of a note (PencilKit). Kept beside the note by its id, so
/// `KnowledgeNote` stays exactly as earlier versions stored it and the migration only adds an
/// entity.
@Model public final class NoteDrawing {
    public var id: UUID = UUID()
    public var noteID: UUID = UUID()
    /// `PKDrawing.dataRepresentation()`, kept outside the database file.
    @Attribute(.externalStorage) public var drawingData: Data?
    /// The page width the note was first written at, in points; other screens scale it to fit.
    public var pageWidth: Double = 0
    public var paperRaw: String = NotePaper.lined.rawValue
    /// Text the device recognised in the handwriting, for search. Empty until recognised.
    public var recognizedText: String = ""
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    public init(noteID: UUID, pageWidth: Double, paper: NotePaper, now: Date = Date()) {
        self.noteID = noteID
        self.pageWidth = pageWidth
        self.paperRaw = paper.rawValue
        self.createdAt = now
        self.updatedAt = now
    }

    public var paper: NotePaper {
        get { NotePaper(rawValue: paperRaw) ?? .lined }
        set { paperRaw = newValue.rawValue }
    }
}

public enum StandardSchema {
    /// The models of schema version 1. Frozen: stores created by earlier builds open with it.
    public static let modelsV1: [any PersistentModel.Type] = [
        UserProfile.self, TaskList.self, TaskItem.self, Subtask.self, StandardEvent.self, CalendarEventReference.self,
        DailyPlan.self, TimeBlock.self, Habit.self, HabitCompletion.self, JournalEntry.self, JournalPhoto.self,
        CollectorCategory.self, CollectorItem.self, CollectorPhoto.self, CollectorCollection.self, KnowledgeNote.self,
        Goal.self, GoalMilestone.self, GoalCheckIn.self, FocusSession.self, AIActionLog.self, PendingDeletion.self,
    ]

    /// Version 2 adds the user's own modules.
    public static let modelsV2: [any PersistentModel.Type] = modelsV1 + [CustomModule.self, CustomEntry.self]

    /// Version 3 adds task time frames.
    public static let modelsV3: [any PersistentModel.Type] = modelsV2 + [TaskWindow.self]

    /// Version 4 adds the free-time log.
    public static let modelsV4: [any PersistentModel.Type] = modelsV3 + [FreeTimeEntry.self]

    /// Version 5 adds the handwriting of notes.
    public static let modelsV5: [any PersistentModel.Type] = modelsV4 + [NoteDrawing.self]

    /// Every model of the current schema.
    public static let models: [any PersistentModel.Type] = modelsV5
}
