import Foundation
import SwiftData
import StandardCore

/// STANDARD's own calendar events and daily plans (time blocks).
/// Apple Calendar events are never stored here — they are read live through EventKit.
@MainActor
public final class PlannerRepository {
    private let changes: ChangeCoordinator
    private var context: ModelContext { changes.context }
    public var calendar: Calendar

    public init(changes: ChangeCoordinator, calendar: Calendar = .current) {
        self.changes = changes
        self.calendar = calendar
    }

    // MARK: Events

    public func event(id: UUID) -> StandardEvent? {
        var descriptor = FetchDescriptor<StandardEvent>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    public func allEvents() -> [StandardEvent] {
        (try? context.fetch(FetchDescriptor<StandardEvent>(sortBy: [SortDescriptor(\.start)]))) ?? []
    }

    /// Occurrences of STANDARD events overlapping `range`, recurring events expanded.
    public func occurrences(in range: DateInterval) -> [AgendaEvent] {
        let end = range.end
        let candidates = (try? context.fetch(FetchDescriptor<StandardEvent>(predicate: #Predicate {
            $0.start < end || $0.recurrenceRuleRaw != nil
        }))) ?? []
        return candidates.flatMap { $0.occurrences(in: range, calendar: calendar) }.sorted { $0.start < $1.start }
    }

    @discardableResult
    public func createEvent(_ draft: EventDraft, id: UUID? = nil, recurrence: RecurrenceRule? = nil, colorHex: String? = nil,
                            reminderMinutes: Int? = nil, category: String? = nil) throws -> StandardEvent {
        let event = StandardEvent(title: draft.title, start: draft.start, end: max(draft.start, draft.end), isAllDay: draft.isAllDay)
        if let id { event.id = id }
        event.location = draft.location
        event.notes = draft.notes
        event.recurrence = recurrence
        event.colorHex = colorHex
        event.reminderMinutes = reminderMinutes
        event.category = category
        event.timeZoneIdentifier = calendar.timeZone.identifier
        context.insert(event)
        try changes.commit(.events)
        return event
    }

    public func apply(_ patch: EventPatch, to event: StandardEvent) throws {
        if let title = patch.title { event.title = title }
        let duration = event.end.timeIntervalSince(event.start)
        if let start = patch.start {
            event.start = start
            if patch.end == nil { event.end = start.addingTimeInterval(duration) }
        }
        if let end = patch.end { event.end = max(event.start, end) }
        if let location = patch.location { event.location = location.isEmpty ? nil : location }
        if let notes = patch.notes { event.notes = notes.isEmpty ? nil : notes }
        event.updatedAt = Date()
        try changes.commit(.events)
    }

    public func saveEdits(to event: StandardEvent) throws {
        if event.end < event.start { event.end = event.start }
        event.updatedAt = Date()
        try changes.commit(.events)
    }

    public func delete(_ event: StandardEvent) throws {
        context.delete(event)
        try changes.commit(.events)
    }

    // MARK: Daily plans

    public func plan(for day: Date) -> DailyPlan? {
        let start = calendar.startOfDay(for: day)
        let end = DayMath.addDays(1, to: start, calendar: calendar)
        let plans = (try? context.fetch(FetchDescriptor<DailyPlan>(predicate: #Predicate { $0.day >= start && $0.day < end },
                                                                     sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
        return plans.first
    }

    public func plans(in range: DateInterval) -> [DailyPlan] {
        let start = range.start, end = range.end
        return (try? context.fetch(FetchDescriptor<DailyPlan>(predicate: #Predicate { $0.day >= start && $0.day < end },
                                                               sortBy: [SortDescriptor(\.day)]))) ?? []
    }

    /// Creates or replaces the plan for a day. Existing blocks are replaced only when
    /// `replaceExisting` is true (Claude's update_daily_plan, or the user accepting a new plan).
    @discardableResult
    public func setPlan(day: Date, blocks: [PlannedBlock], notes: String?, source: String, replaceExisting: Bool,
                        id: UUID? = nil) throws -> DailyPlan {
        let dayStart = calendar.startOfDay(for: day)
        let target: DailyPlan
        if let existing = self.plan(for: dayStart) {
            target = existing
            if replaceExisting {
                for block in existing.blocks ?? [] { context.delete(block) }
            }
        } else {
            target = DailyPlan(day: dayStart)
            if let id { target.id = id }
            context.insert(target)
        }
        for block in blocks {
            let model = TimeBlock(title: block.title, start: block.interval.start, end: block.interval.end, kind: block.kind, taskID: block.taskID)
            model.plan = target
            context.insert(model)
        }
        if let notes { target.notes = notes }
        target.sourceRaw = source
        target.updatedAt = Date()
        try changes.commit(.plans)
        return target
    }

    public func addBlock(_ block: PlannedBlock, on day: Date) throws {
        try setPlan(day: day, blocks: [block], notes: nil, source: plan(for: day)?.sourceRaw ?? "manual", replaceExisting: false)
    }

    public func updateBlock(_ block: TimeBlock, start: Date, end: Date, title: String? = nil) throws {
        block.start = start
        block.end = max(start, end)
        if let title { block.title = title }
        block.plan?.updatedAt = Date()
        try changes.commit(.plans)
    }

    public func deleteBlock(_ block: TimeBlock) throws {
        block.plan?.updatedAt = Date()
        context.delete(block)
        try changes.commit(.plans)
    }

    public func deletePlan(_ plan: DailyPlan) throws {
        context.delete(plan)
        try changes.commit(.plans)
    }
}
