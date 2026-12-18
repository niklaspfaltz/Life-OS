import Foundation
import StandardCore
import StandardData

/// Applies a validated, authorised `ToolWrite` to the repositories: commands from the
/// bridge, directly or after the user's approval.
@MainActor
public final class ToolWriteApplier {
    public struct Outcome: Sendable {
        /// Reference of the created/changed entity, e.g. "task:UUID".
        public var entityRef: String?
        /// Short human-readable description for the audit log.
        public var summary: String
        /// What Claude sees as the tool result.
        public var result: JSONValue
    }

    private let store: DataStore
    private let calendarProvider: CalendarProviding
    private let preferences: PreferencesStore
    /// Where Claude's drafts go (`draft_email`); nil where this build has no mail.
    private let mail: MailStore?
    public var calendar: Calendar

    public init(store: DataStore, calendarProvider: CalendarProviding, preferences: PreferencesStore, mail: MailStore? = nil,
                calendar: Calendar = .current) {
        self.store = store
        self.calendarProvider = calendarProvider
        self.preferences = preferences
        self.mail = mail
        self.calendar = calendar
    }

    /// Whether the target of an update is an Apple Calendar occurrence (always needs confirmation).
    public func targetsExternalCalendarEvent(toolName: String, arguments: [String: JSONValue]) -> Bool {
        guard toolName == "update_calendar_event", let id = arguments["id"]?.stringValue else { return false }
        return id.hasPrefix("ek-")
    }

    /// - Parameters:
    ///   - assignedID: the id the bridge pre-assigned for creates (external commands).
    ///   - source / clientName / remoteCommandID: recorded with deletion requests.
    public func apply(_ write: ToolWrite, assignedID: String? = nil, source: AIActionLog.Source, clientName: String,
                      remoteCommandID: String? = nil) throws -> Outcome {
        let newID = try assignedID.map { value -> UUID in
            guard let uuid = UUID(uuidString: value) else { throw ToolWriteError("Invalid assigned id.") }
            return uuid
        }
        switch write {
        case .createEvent(let draft):
            if draft.destination == .apple {
                let event = try calendarProvider.createEvent(draft, calendarID: preferences.planner.defaultAppleCalendarID)
                return created("external_event", event.id, "Added “\(draft.title)” to Apple Calendar")
            }
            let event = try store.planner.createEvent(draft, id: newID)
            return created("event", event.id.uuidString, "Created event “\(event.title)”")

        case .updateEvent(let patch):
            if patch.id.hasPrefix("ek-") {
                guard calendarProvider.containsEvent(externalID: patch.id) else { throw ToolWriteError("Event not found.") }
                try calendarProvider.updateEvent(externalID: patch.id, patch: patch)
                return updated("external_event", patch.id, "Updated an Apple Calendar event")
            }
            let parts = patch.id.split(separator: "@", maxSplits: 1).map(String.init)
            guard let uuid = UUID(uuidString: parts[0]), let event = store.planner.event(id: uuid) else {
                throw ToolWriteError("Event not found.")
            }
            if parts.count > 1, patch.start != nil || patch.end != nil {
                throw ToolWriteError("This is one occurrence of a repeating event. Its time can only be changed in Life OS.")
            }
            try store.planner.apply(patch, to: event)
            return updated("event", event.id.uuidString, "Updated event “\(event.title)”")

        case .createTask(let draft):
            let task = try store.tasks.create(draft, id: newID)
            return created("task", task.id.uuidString, "Created task “\(task.title)”")

        case .updateTask(let patch):
            let task = try required(store.tasks.task(id: uuid(patch.id)), "Task")
            try store.tasks.apply(patch, to: task)
            return updated("task", task.id.uuidString, "Updated task “\(task.title)”")

        case .completeTask(let id):
            let task = try required(store.tasks.task(id: uuid(id)), "Task")
            let next = try store.tasks.setCompleted(task, true)
            var result: [String: JSONValue] = ["status": "applied", "id": .string(task.id.uuidString), "kind": "task"]
            if let next { result["nextOccurrenceId"] = .string(next.id.uuidString) }
            return Outcome(entityRef: "task:\(task.id.uuidString)", summary: "Completed task “\(task.title)”", result: .object(result))

        case .createHabit(let draft):
            let habit = try store.habits.create(draft, id: newID)
            return created("habit", habit.id.uuidString, "Created habit “\(habit.name)”")

        case .updateHabit(let patch):
            let habit = try required(store.habits.habit(id: uuid(patch.id)), "Habit")
            try store.habits.apply(patch, to: habit)
            return updated("habit", habit.id.uuidString, "Updated habit “\(habit.name)”")

        case .createJournalEntry(let draft):
            let entry = try store.journal.create(draft, id: newID)
            return created("journal_entry", entry.id.uuidString, "Wrote a journal entry")

        case .updateJournalEntry(let patch):
            let entry = try required(store.journal.entry(id: uuid(patch.id)), "Journal entry")
            try store.journal.apply(patch, to: entry)
            return updated("journal_entry", entry.id.uuidString, "Updated a journal entry")

        case .addCollectionItem(let draft):
            let item = try store.collector.create(draft, id: newID)
            return created("collection_item", item.id.uuidString, "Added “\(item.name)” to the Collector")

        case .updateCollectionItem(let patch):
            let item = try required(store.collector.item(id: uuid(patch.id)), "Item")
            try store.collector.apply(patch, to: item)
            return updated("collection_item", item.id.uuidString, "Updated “\(item.name)”")

        case .createNote(let draft):
            let note = try store.knowledge.create(draft, id: newID)
            return created("note", note.id.uuidString, "Created note “\(note.title)”")

        case .updateNote(let patch):
            let note = try required(store.knowledge.note(id: uuid(patch.id)), "Note")
            try store.knowledge.apply(patch, to: note)
            return updated("note", note.id.uuidString, "Updated note “\(note.title)”")

        case .createGoal(let draft):
            let goal = try store.goals.create(draft, id: newID)
            return created("goal", goal.id.uuidString, "Created goal “\(goal.title)”")

        case .updateGoal(let patch):
            let goal = try required(store.goals.goal(id: uuid(patch.id)), "Goal")
            try store.goals.apply(patch, to: goal)
            return updated("goal", goal.id.uuidString, "Updated goal “\(goal.title)”")

        case .setDailyPlan(let draft):
            if !draft.replacesExisting, store.planner.plan(for: draft.day) != nil {
                throw ToolWriteError("A plan for this day already exists. Use update_daily_plan to replace it.")
            }
            let plan = try store.planner.setPlan(day: draft.day, blocks: draft.blocks, notes: draft.notes, source: "claude",
                                                 replaceExisting: draft.replacesExisting, id: newID)
            let day = DayMath.dayKey(draft.day, calendar: calendar)
            return Outcome(entityRef: "daily_plan:\(plan.id.uuidString)", summary: "Planned \(draft.blocks.count) blocks for \(day)",
                           result: ["status": "applied", "id": .string(plan.id.uuidString), "kind": "daily_plan", "date": .string(day)])

        case .createCustomModule(let definition):
            let module = try store.custom.create(definition, id: newID, source: .claude)
            return created("custom_module", module.id.uuidString, "Created module “\(module.definition.name)”")

        case .updateCustomModule(let id, let patch):
            let module = try required(store.custom.module(id: uuid(id)), "Module")
            try store.custom.update(module, to: try patch.applied(to: module.definition), source: .claude)
            return updated("custom_module", module.id.uuidString, "Changed module “\(module.definition.name)”")

        case .addCustomEntry(let draft):
            let module = try required(store.custom.module(id: uuid(draft.moduleID)), "Module")
            let entry = try store.custom.addEntry(to: module, date: draft.date ?? Date(), values: draft.values, note: draft.note ?? "",
                                                  id: newID)
            return created("custom_entry", entry.id.uuidString, "Added an entry to “\(module.definition.name)”")

        case .updateCustomEntry(let patch):
            let entry = try required(store.custom.entry(id: uuid(patch.id)), "Entry")
            try store.custom.updateEntry(entry, date: patch.date, values: patch.values, note: patch.note)
            return updated("custom_entry", entry.id.uuidString, "Updated an entry of “\(entry.module?.definition.name ?? "a module")”")

        case .updateAppLayout(let patch):
            let next = try patch.applied(to: preferences.layout)
            let changes = AppLayoutChanges.describe(from: preferences.layout, to: next)
            let ref = "app_layout:\(BridgePayloadBuilder.appLayoutID)"
            guard preferences.applyLayoutChange(next, summary: patch.summary, requestedBy: clientName) != nil else {
                return Outcome(entityRef: ref, summary: "Look and layout already as asked",
                               result: ["status": "unchanged", "kind": "app_layout", "id": .string(BridgePayloadBuilder.appLayoutID),
                                        "message": "The look and layout already looked like this; nothing changed."])
            }
            return Outcome(entityRef: ref, summary: patch.summary,
                           result: ["status": "applied", "kind": "app_layout", "id": .string(BridgePayloadBuilder.appLayoutID),
                                    "changes": .array(changes.map { .string($0) })])

        case .setAvailabilityRule(let draft):
            let rule = try changePlanning {
                try $0.setRule(match: draft.match, value: draft.value, category: draft.category, origin: .claude, now: Date())
            }
            let entries = rule.match == .title ? "Entries with “\(rule.value)” in the title" : "Entries in the calendar “\(rule.value)”"
            return Outcome(entityRef: Self.planningRef, summary: write.summary(calendar: calendar),
                           result: ["status": "applied", "kind": "availability_rule", "id": .string(rule.id.uuidString),
                                    "message": .string("\(entries) now count as “\(rule.category.title)”. get_day_context shows it after the app's next sync; the user can remove the rule in Settings → Planner.")])

        case .addActivityIdea(let draft):
            let idea = try changePlanning {
                try $0.addIdea(title: draft.title, minutes: draft.minutes, category: draft.category, times: draft.times,
                               freeDaysOnly: draft.freeDaysOnly, origin: .claude)
            }
            return Outcome(entityRef: Self.planningRef, summary: write.summary(calendar: calendar),
                           result: ["status": "applied", "kind": "activity_idea", "id": .string(idea.id),
                                    "message": .string("Life OS now suggests “\(idea.title)” when there is time for it. The user can turn it down or remove it.")])

        case .draftEmail(let request):
            // Claude cannot send mail: the draft waits in Life OS for the user to check and send.
            guard let mail else { throw ToolWriteError("Mail is not available on this device.") }
            let draft = try mail.addClaudeDraft(request, id: newID ?? UUID())
            return Outcome(entityRef: "mail_draft:\(draft.id.uuidString)", summary: write.summary(calendar: calendar),
                           result: ["status": "applied", "kind": "mail_draft", "id": .string(draft.id.uuidString),
                                    "message": "The draft waits in Life OS under Drafts to check. The user sends it; Claude cannot."])

        case .rateFreeTime(let ratings):
            // Only activities the user logged; the user's own ratings stay (FreeTimeProfile.rate refuses them).
            let logged = store.freeTime.activityKeys(lastDays: FreeTimeLog.sharedDays)
            if let unknown = ratings.first(where: { !logged.contains(FreeTimeLog.key($0.activity)) }) {
                throw ToolWriteError("No free time called “\(unknown.activity)” was logged in the last 12 weeks. Rate only activities get_free_time lists.")
            }
            let now = Date()
            try changeFreeTime { profile in
                for rating in ratings {
                    try profile.rate(rating.activity, as: rating.rating, reason: rating.reason, origin: .claude, now: now)
                }
            }
            let count = ratings.count == 1 ? "1 activity" : "\(ratings.count) activities"
            return Outcome(entityRef: Self.freeTimeRef, summary: write.summary(calendar: calendar),
                           result: ["status": "applied", "kind": "free_time_profile", "id": .string(BridgePayloadBuilder.freeTimeProfileID),
                                    "message": .string("Rated \(count). The user sees the ratings in the weekly review under Free time and can change them.")])

        case .logFreeTime(let draft):
            // Only free time: calendar entries and focus sessions count by themselves. The time
            // joins the activity's entry of that day when it has one, as the server expects.
            try FreeTimeLogDraft.checkDay(draft.day, now: Date(), calendar: calendar)
            let id: UUID
            do {
                id = try store.freeTime.add(draft.activity, minutes: draft.minutes, on: draft.day, id: newID)
            } catch let error as FreeTimeError {
                throw ToolWriteError(error.message)
            }
            return Outcome(entityRef: "free_time_entry:\(id.uuidString)", summary: write.summary(calendar: calendar),
                           result: ["status": "applied", "kind": "free_time_entry", "id": .string(id.uuidString),
                                    "message": .string("Logged \(FreeTimeLog.duration(draft.minutes)) of “\(draft.activity)”. The user sees it under Free time and can change it.")])

        case .requestDeletion(let request):
            let pending = try store.claude.requestDeletion(request, source: source, clientName: clientName, remoteCommandID: remoteCommandID)
            return Outcome(entityRef: pending.entityRef, summary: "Asked to delete “\(pending.entityTitle)”",
                           result: ["status": "pending_user_approval",
                                    "message": "The user must approve this deletion in Life OS. Nothing has been deleted."])
        }
    }

    /// What an approval card lists besides the summary: the exact module change, worked out
    /// against the module as it is now.
    public func preview(_ write: ToolWrite) -> [String] {
        switch write {
        case .createCustomModule(let definition):
            return CustomModuleChanges.describe(from: nil, to: definition.normalized())
        case .updateCustomModule(let id, let patch):
            guard let uuid = UUID(uuidString: id), let module = store.custom.module(id: uuid) else { return ["The module no longer exists."] }
            let current = module.definition
            do {
                return ["Module “\(current.name)”"] + CustomModuleChanges.describe(from: current, to: try patch.applied(to: current))
            } catch {
                return ["Module “\(current.name)”", (error as? ToolWriteError)?.message ?? error.localizedDescription]
            }
        case .updateAppLayout(let patch):
            do {
                let changes = AppLayoutChanges.describe(from: preferences.layout, to: try patch.applied(to: preferences.layout))
                return changes.isEmpty ? ["Nothing would change: the app already looks like this."] : changes
            } catch {
                return [(error as? ToolWriteError)?.message ?? error.localizedDescription]
            }
        default:
            return []
        }
    }

    private static let planningRef = "planning_profile:\(BridgePayloadBuilder.planningProfileID)"
    private static let freeTimeRef = "free_time_profile:\(BridgePayloadBuilder.freeTimeProfileID)"

    /// Changes the free-time ratings; what they refuse becomes the tool error Claude sees.
    /// All ratings of one call are saved together or not at all.
    private func changeFreeTime(_ change: (inout FreeTimeProfile) throws -> Void) throws {
        do {
            try preferences.updateFreeTime(change)
        } catch let error as FreeTimeError {
            throw ToolWriteError(error.message)
        }
    }

    /// Changes the planning profile; what it refuses becomes the tool error Claude sees.
    private func changePlanning<T>(_ change: (inout PlanningProfile) throws -> T) throws -> T {
        do {
            return try preferences.updatePlanning(change)
        } catch let error as PlanningError {
            throw ToolWriteError(error.message)
        }
    }

    private func uuid(_ value: String) throws -> UUID {
        guard let id = UUID(uuidString: value) else { throw ToolWriteError("Invalid id \(value).") }
        return id
    }

    private func required<T>(_ value: T?, _ name: String) throws -> T {
        guard let value else { throw ToolWriteError("\(name) not found.") }
        return value
    }

    private func created(_ kind: String, _ id: String, _ summary: String) -> Outcome {
        Outcome(entityRef: "\(kind):\(id)", summary: summary,
                result: ["status": "applied", "id": .string(id), "kind": .string(kind)])
    }

    private func updated(_ kind: String, _ id: String, _ summary: String) -> Outcome {
        Outcome(entityRef: "\(kind):\(id)", summary: summary,
                result: ["status": "applied", "id": .string(id), "kind": .string(kind)])
    }
}
