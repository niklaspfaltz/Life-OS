import Foundation

/// Typed form of every Claude write tool. The bridge command applier turns tool arguments
/// into a `ToolWrite` and hands it to the repositories, so validation and semantics live in one tested place.
/// Semantic checks mirror backend/src/mcp/writes.ts `checkSemantics`.
public enum ToolWrite: Equatable, Sendable {
    case createEvent(EventDraft)
    case updateEvent(EventPatch)
    case createTask(TaskDraft)
    case updateTask(TaskPatch)
    case completeTask(id: String)
    case createHabit(HabitDraft)
    case updateHabit(HabitPatch)
    case createJournalEntry(JournalDraft)
    case updateJournalEntry(JournalPatch)
    case addCollectionItem(CollectionItemDraft)
    case updateCollectionItem(CollectionItemPatch)
    case createNote(NoteDraft)
    case updateNote(NotePatch)
    case createGoal(GoalDraft)
    case updateGoal(GoalPatch)
    case setDailyPlan(DailyPlanDraft)
    case createCustomModule(CustomModuleDefinition)
    case updateCustomModule(id: String, patch: CustomModulePatch)
    case addCustomEntry(CustomEntryDraft)
    case updateCustomEntry(CustomEntryPatch)
    case updateAppLayout(AppLayoutPatch)
    case setAvailabilityRule(AvailabilityRuleDraft)
    case addActivityIdea(ActivityIdeaDraft)
    case rateFreeTime([FreeTimeRatingDraft])
    case logFreeTime(FreeTimeLogDraft)
    case draftEmail(EmailDraftRequest)
    case requestDeletion(DeletionRequest)

    /// Entity the write targets (updates, completion, deletion); nil for creates.
    public var targetID: String? {
        switch self {
        case .updateEvent(let p): p.id
        case .updateTask(let p): p.id
        case .completeTask(let id): id
        case .updateHabit(let p): p.id
        case .updateJournalEntry(let p): p.id
        case .updateCollectionItem(let p): p.id
        case .updateNote(let p): p.id
        case .updateGoal(let p): p.id
        case .updateCustomModule(let id, _): id
        case .updateCustomEntry(let p): p.id
        case .requestDeletion(let r): r.id
        default: nil
        }
    }
}

/// `set_availability_rule`: what entries with a title or in a calendar mean for free time.
public struct AvailabilityRuleDraft: Equatable, Sendable {
    public var match: AvailabilityRule.Match
    public var value: String
    public var category: TimeCategory

    public init(match: AvailabilityRule.Match, value: String, category: TimeCategory) {
        self.match = match
        self.value = value
        self.category = category
    }
}

/// `rate_free_time`: how one activity of the user's free time counts, and why.
public struct FreeTimeRatingDraft: Equatable, Sendable {
    public var activity: String
    public var rating: FreeTimeRating
    public var reason: String

    /// Activities one call may rate.
    public static let maxPerCall = 30

    public init(activity: String, rating: FreeTimeRating, reason: String = "") {
        self.activity = activity
        self.rating = rating
        self.reason = reason
    }
}

/// `log_free_time`: what the user did in their free time on one day, as they told Claude.
public struct FreeTimeLogDraft: Equatable, Sendable {
    public var day: Date
    public var activity: String
    public var minutes: Int

    /// Days before today Claude may log: the last week, as `get_free_time` shows its split.
    public static let daysBack = 6

    public init(day: Date, activity: String, minutes: Int) {
        self.day = day
        self.activity = activity
        self.minutes = minutes
    }

    /// Today or one of the `daysBack` days before it, in the user's calendar.
    public static func checkDay(_ day: Date, now: Date, calendar: Calendar) throws {
        let today = calendar.startOfDay(for: now)
        let first = DayMath.addDays(-daysBack, to: today, calendar: calendar)
        let start = calendar.startOfDay(for: day)
        guard start >= first, start <= today else {
            throw ToolWriteError("date must be today or one of the \(daysBack) days before (\(DayMath.dayKey(first, calendar: calendar)) to \(DayMath.dayKey(today, calendar: calendar))).")
        }
    }
}

/// `add_activity_idea`: an idea the day planner may suggest.
public struct ActivityIdeaDraft: Equatable, Sendable {
    public var title: String
    public var minutes: Int
    public var category: ActivityIdea.Category
    public var times: [ActivityIdea.TimeOfDay]
    public var freeDaysOnly: Bool

    public init(title: String, minutes: Int, category: ActivityIdea.Category, times: [ActivityIdea.TimeOfDay] = [],
                freeDaysOnly: Bool = false) {
        self.title = title
        self.minutes = minutes
        self.category = category
        self.times = times
        self.freeDaysOnly = freeDaysOnly
    }
}

public struct ToolWriteError: Error, Equatable, Sendable, CustomStringConvertible {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

public struct EventDraft: Equatable, Sendable {
    public enum Destination: String, Sendable { case standard, apple }
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    public var notes: String?
    public var destination: Destination

    public init(title: String, start: Date, end: Date, isAllDay: Bool, location: String? = nil, notes: String? = nil, destination: Destination) {
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.destination = destination
    }
}

public struct EventPatch: Equatable, Sendable {
    public var id: String
    public var title: String?
    public var start: Date?
    public var end: Date?
    public var location: String?
    public var notes: String?

    public init(id: String, title: String? = nil, start: Date? = nil, end: Date? = nil, location: String? = nil, notes: String? = nil) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.location = location
        self.notes = notes
    }
}

public struct TaskDraft: Equatable, Sendable {
    public var title: String
    public var notes: String?
    public var dueDate: Date?
    public var dueHasTime: Bool
    public var priority: TaskPriority
    public var estimatedMinutes: Int?
    public var listName: String?
    public var tags: [String]

    public init(title: String, notes: String? = nil, dueDate: Date? = nil, dueHasTime: Bool, priority: TaskPriority, estimatedMinutes: Int? = nil, listName: String? = nil, tags: [String] = []) {
        self.title = title
        self.notes = notes
        self.dueDate = dueDate
        self.dueHasTime = dueHasTime
        self.priority = priority
        self.estimatedMinutes = estimatedMinutes
        self.listName = listName
        self.tags = tags
    }
}

public struct TaskPatch: Equatable, Sendable {
    public var id: String
    public var title: String?
    public var notes: String?
    /// Outer nil: unchanged. Inner nil: due date removed.
    public var dueDate: Date??
    public var dueHasTime: Bool?
    public var priority: TaskPriority?
    public var estimatedMinutes: Int?
    public var scheduledStart: Date?
    public var tags: [String]?

    public init(id: String, title: String? = nil, notes: String? = nil, dueDate: Date?? = nil, dueHasTime: Bool? = nil, priority: TaskPriority? = nil, estimatedMinutes: Int? = nil, scheduledStart: Date? = nil, tags: [String]? = nil) {
        self.id = id
        self.title = title
        self.notes = notes
        self.dueDate = dueDate
        self.dueHasTime = dueHasTime
        self.priority = priority
        self.estimatedMinutes = estimatedMinutes
        self.scheduledStart = scheduledStart
        self.tags = tags
    }
}

public struct HabitDraft: Equatable, Sendable {
    public var name: String
    public var schedule: HabitSchedule
    public var routine: HabitRoutine
    public var category: String?

    public init(name: String, schedule: HabitSchedule, routine: HabitRoutine, category: String? = nil) {
        self.name = name
        self.schedule = schedule
        self.routine = routine
        self.category = category
    }
}

public struct HabitPatch: Equatable, Sendable {
    public var id: String
    public var name: String?
    public var schedule: HabitSchedule?
    public var routine: HabitRoutine?
    public var isArchived: Bool?

    public init(id: String, name: String? = nil, schedule: HabitSchedule? = nil, routine: HabitRoutine? = nil, isArchived: Bool? = nil) {
        self.id = id
        self.name = name
        self.schedule = schedule
        self.routine = routine
        self.isArchived = isArchived
    }
}

public struct JournalDraft: Equatable, Sendable {
    public var day: Date
    public var title: String?
    public var body: String
    public var mood: Mood?
    public var gratitude: [String]
    public var tags: [String]

    public init(day: Date, title: String? = nil, body: String, mood: Mood? = nil, gratitude: [String] = [], tags: [String] = []) {
        self.day = day
        self.title = title
        self.body = body
        self.mood = mood
        self.gratitude = gratitude
        self.tags = tags
    }
}

public struct JournalPatch: Equatable, Sendable {
    public var id: String
    public var title: String?
    public var body: String?
    public var mood: Mood?
    public var tags: [String]?

    public init(id: String, title: String? = nil, body: String? = nil, mood: Mood? = nil, tags: [String]? = nil) {
        self.id = id
        self.title = title
        self.body = body
        self.mood = mood
        self.tags = tags
    }
}

public struct CollectionItemDraft: Equatable, Sendable {
    public var name: String
    public var brand: String?
    public var category: String
    public var purchaseDate: Date?
    public var purchasePrice: MoneyAmount?
    public var rating: Int?
    public var notes: String?
    public var isWishlist: Bool

    public init(name: String, brand: String? = nil, category: String, purchaseDate: Date? = nil, purchasePrice: MoneyAmount? = nil, rating: Int? = nil, notes: String? = nil, isWishlist: Bool) {
        self.name = name
        self.brand = brand
        self.category = category
        self.purchaseDate = purchaseDate
        self.purchasePrice = purchasePrice
        self.rating = rating
        self.notes = notes
        self.isWishlist = isWishlist
    }
}

public struct CollectionItemPatch: Equatable, Sendable {
    public var id: String
    public var name: String?
    public var brand: String?
    public var rating: Int?
    public var notes: String?
    public var isWishlist: Bool?
    public var isFavorite: Bool?

    public init(id: String, name: String? = nil, brand: String? = nil, rating: Int? = nil, notes: String? = nil, isWishlist: Bool? = nil, isFavorite: Bool? = nil) {
        self.id = id
        self.name = name
        self.brand = brand
        self.rating = rating
        self.notes = notes
        self.isWishlist = isWishlist
        self.isFavorite = isFavorite
    }
}

public struct NoteDraft: Equatable, Sendable {
    public var title: String
    public var body: String
    public var kind: KnowledgeKind
    public var tags: [String]

    public init(title: String, body: String, kind: KnowledgeKind, tags: [String] = []) {
        self.title = title
        self.body = body
        self.kind = kind
        self.tags = tags
    }
}

public struct NotePatch: Equatable, Sendable {
    public var id: String
    public var title: String?
    public var body: String?
    public var tags: [String]?
    public var isFavorite: Bool?

    public init(id: String, title: String? = nil, body: String? = nil, tags: [String]? = nil, isFavorite: Bool? = nil) {
        self.id = id
        self.title = title
        self.body = body
        self.tags = tags
        self.isFavorite = isFavorite
    }
}

public struct GoalDraft: Equatable, Sendable {
    public var title: String
    public var details: String?
    public var horizon: GoalHorizon
    public var deadline: Date?
    public var milestones: [String]

    public init(title: String, details: String? = nil, horizon: GoalHorizon, deadline: Date? = nil, milestones: [String] = []) {
        self.title = title
        self.details = details
        self.horizon = horizon
        self.deadline = deadline
        self.milestones = milestones
    }
}

public struct GoalPatch: Equatable, Sendable {
    public var id: String
    public var title: String?
    public var details: String?
    public var deadline: Date?
    public var progress: Double?
    public var completeMilestoneID: String?

    public init(id: String, title: String? = nil, details: String? = nil, deadline: Date? = nil, progress: Double? = nil, completeMilestoneID: String? = nil) {
        self.id = id
        self.title = title
        self.details = details
        self.deadline = deadline
        self.progress = progress
        self.completeMilestoneID = completeMilestoneID
    }
}

public struct DailyPlanDraft: Equatable, Sendable {
    public var day: Date
    public var blocks: [PlannedBlock]
    public var notes: String?
    /// true for update_daily_plan (replaces an existing plan).
    public var replacesExisting: Bool

    public init(day: Date, blocks: [PlannedBlock] = [], notes: String? = nil, replacesExisting: Bool) {
        self.day = day
        self.blocks = blocks
        self.notes = notes
        self.replacesExisting = replacesExisting
    }
}

public struct CustomEntryDraft: Equatable, Sendable {
    public var moduleID: String
    /// nil: now.
    public var date: Date?
    public var values: [String: JSONValue]
    public var note: String?

    public init(moduleID: String, date: Date? = nil, values: [String: JSONValue], note: String? = nil) {
        self.moduleID = moduleID
        self.date = date
        self.values = values
        self.note = note
    }
}

public struct CustomEntryPatch: Equatable, Sendable {
    public var id: String
    public var date: Date?
    /// Merged into the stored values; an explicit null removes a value.
    public var values: [String: JSONValue]
    public var note: String?

    public init(id: String, date: Date? = nil, values: [String: JSONValue] = [:], note: String? = nil) {
        self.id = id
        self.date = date
        self.values = values
        self.note = note
    }
}

public struct DeletionRequest: Equatable, Sendable {
    public var entityType: String
    public var id: String
    public var reason: String?

    public init(entityType: String, id: String, reason: String? = nil) {
        self.entityType = entityType
        self.id = id
        self.reason = reason
    }
}

public enum ToolWriteParser {
    /// Parses already schema-validated arguments (`ToolArgumentValidator`) and applies the
    /// semantic checks a schema cannot express. `calendar` carries the user's time zone.
    public static func parse(toolName: String, arguments: [String: JSONValue], calendar: Calendar) throws -> ToolWrite {
        let a = Reader(values: arguments, calendar: calendar)
        switch toolName {
        case "create_calendar_event":
            let start = try a.dateTime("start", required: true)!
            let end = try a.dateTime("end", required: true)!
            guard end >= start else { throw ToolWriteError("end must not be before start.") }
            return .createEvent(EventDraft(
                title: try a.requiredString("title"), start: start, end: end, isAllDay: a.bool("isAllDay") ?? false,
                location: a.string("location"), notes: a.string("notes"),
                destination: EventDraft.Destination(rawValue: a.string("destination") ?? "standard") ?? .standard))
        case "update_calendar_event":
            let start = try a.dateTime("start"), end = try a.dateTime("end")
            if let start, let end, end < start { throw ToolWriteError("end must not be before start.") }
            return .updateEvent(EventPatch(id: try a.requiredString("id"), title: a.string("title"), start: start, end: end,
                                           location: a.string("location"), notes: a.string("notes")))
        case "create_task":
            let due = try a.due("dueDate")
            return .createTask(TaskDraft(
                title: try a.requiredString("title"), notes: a.string("notes"), dueDate: due?.date ?? nil,
                dueHasTime: due?.hasTime ?? false, priority: TaskPriority(name: a.string("priority") ?? "none"),
                estimatedMinutes: a.int("estimatedMinutes"), listName: a.string("listName"), tags: a.strings("tags") ?? []))
        case "update_task":
            let due = try a.due("dueDate")
            return .updateTask(TaskPatch(
                id: try a.requiredString("id"), title: a.string("title"), notes: a.string("notes"),
                dueDate: due.map { $0.date }, dueHasTime: due.map { $0.hasTime },
                priority: a.string("priority").map(TaskPriority.init(name:)), estimatedMinutes: a.int("estimatedMinutes"),
                scheduledStart: try a.dateTime("scheduledStart"), tags: a.strings("tags")))
        case "complete_task":
            return .completeTask(id: try a.requiredString("id"))
        case "create_habit":
            return .createHabit(HabitDraft(
                name: try a.requiredString("name"), schedule: try a.schedule() ?? .daily,
                routine: HabitRoutine(rawValue: a.string("routine") ?? "") ?? .anytime, category: a.string("category")))
        case "update_habit":
            return .updateHabit(HabitPatch(
                id: try a.requiredString("id"), name: a.string("name"), schedule: try a.schedule(),
                routine: a.string("routine").flatMap(HabitRoutine.init(rawValue:)), isArchived: a.bool("isArchived")))
        case "create_journal_entry":
            let day = try a.day("day") ?? DayMath.startOfDay(Date(), calendar: calendar)
            return .createJournalEntry(JournalDraft(
                day: day, title: a.string("title"), body: try a.requiredString("body"),
                mood: a.int("mood").flatMap(Mood.init(rawValue:)), gratitude: a.strings("gratitude") ?? [], tags: a.strings("tags") ?? []))
        case "update_journal_entry":
            return .updateJournalEntry(JournalPatch(
                id: try a.requiredString("id"), title: a.string("title"), body: a.string("body"),
                mood: a.int("mood").flatMap(Mood.init(rawValue:)), tags: a.strings("tags")))
        case "add_collection_item":
            var price: MoneyAmount?
            if let amount = a.double("purchasePrice") {
                guard let currency = a.string("currency") else { throw ToolWriteError("currency is required with purchasePrice.") }
                price = MoneyAmount(major: amount, currencyCode: currency.uppercased())
            }
            return .addCollectionItem(CollectionItemDraft(
                name: try a.requiredString("name"), brand: a.string("brand"), category: try a.requiredString("category"),
                purchaseDate: try a.day("purchaseDate"), purchasePrice: price, rating: a.int("rating"),
                notes: a.string("notes"), isWishlist: a.bool("isWishlist") ?? false))
        case "update_collection_item":
            return .updateCollectionItem(CollectionItemPatch(
                id: try a.requiredString("id"), name: a.string("name"), brand: a.string("brand"), rating: a.int("rating"),
                notes: a.string("notes"), isWishlist: a.bool("isWishlist"), isFavorite: a.bool("isFavorite")))
        case "create_note":
            return .createNote(NoteDraft(
                title: try a.requiredString("title"), body: a.string("body") ?? "",
                kind: KnowledgeKind(rawValue: a.string("kind") ?? "") ?? .note, tags: a.strings("tags") ?? []))
        case "update_note":
            return .updateNote(NotePatch(id: try a.requiredString("id"), title: a.string("title"), body: a.string("body"),
                                         tags: a.strings("tags"), isFavorite: a.bool("isFavorite")))
        case "create_goal":
            return .createGoal(GoalDraft(
                title: try a.requiredString("title"), details: a.string("details"),
                horizon: GoalHorizon(rawValue: a.string("horizon") ?? "") ?? .short, deadline: try a.day("deadline"),
                milestones: a.strings("milestones") ?? []))
        case "update_goal":
            let progress = a.double("progress")
            if let progress, !(0...1).contains(progress) { throw ToolWriteError("progress must be between 0 and 1.") }
            return .updateGoal(GoalPatch(id: try a.requiredString("id"), title: a.string("title"), details: a.string("details"),
                                         deadline: try a.day("deadline"), progress: progress,
                                         completeMilestoneID: a.string("completeMilestoneId")))
        case "create_daily_plan", "update_daily_plan":
            guard let day = try a.day("date") else { throw ToolWriteError("date is required.") }
            return .setDailyPlan(DailyPlanDraft(day: day, blocks: try a.blocks(), notes: a.string("notes"),
                                                replacesExisting: toolName == "update_daily_plan"))
        case "create_custom_module":
            let definition = CustomModuleDefinition.make(
                name: try a.requiredString("name"), symbol: a.string("symbol"), fields: try a.customFields("fields"),
                primaryFieldID: a.nullable("primaryFieldId"),
                aggregation: a.string("aggregation").flatMap(CustomAggregation.init(rawValue:)),
                chart: a.string("chart").flatMap(CustomChartStyle.init(rawValue:)),
                showOnHome: a.bool("showOnHome") ?? true, dailyGoal: a.double("dailyGoal")).normalized()
            try definition.validate()
            return .createCustomModule(definition)
        case "update_custom_module":
            let patch = CustomModulePatch(
                name: a.string("name"), symbol: a.string("symbol"), addFields: try a.customFields("addFields", required: false),
                updateFields: a.fieldUpdates(), removeFieldIDs: a.strings("removeFieldIds") ?? [],
                primaryFieldID: a.nullable("primaryFieldId"),
                aggregation: a.string("aggregation").flatMap(CustomAggregation.init(rawValue:)),
                chart: a.string("chart").flatMap(CustomChartStyle.init(rawValue:)), showOnHome: a.bool("showOnHome"),
                dailyGoal: a.nullableDouble("dailyGoal"))
            guard !patch.isEmpty else { throw ToolWriteError("The change is empty.") }
            return .updateCustomModule(id: try a.requiredString("id"), patch: patch)
        case "add_custom_entry":
            return .addCustomEntry(CustomEntryDraft(moduleID: try a.requiredString("moduleId"), date: try a.entryDate("date"),
                                                    values: a.value("values")?.objectValue ?? [:], note: a.string("note")))
        case "update_custom_entry":
            let patch = CustomEntryPatch(id: try a.requiredString("id"), date: try a.entryDate("date"),
                                         values: a.value("values")?.objectValue ?? [:], note: a.rawString("note"))
            guard patch.date != nil || !patch.values.isEmpty || patch.note != nil else { throw ToolWriteError("The change is empty.") }
            return .updateCustomEntry(patch)
        case "update_app_layout":
            return .updateAppLayout(try AppLayoutPatch(arguments: arguments))
        case "set_availability_rule":
            guard let match = a.string("match").flatMap(AvailabilityRule.Match.init(rawValue:)) else {
                throw ToolWriteError("match must be title or calendar.")
            }
            let value = try a.requiredString("value")
            guard value.count <= AvailabilityRule.maxValueLength else {
                throw ToolWriteError("value may be at most \(AvailabilityRule.maxValueLength) characters.")
            }
            guard let category = a.string("category").flatMap(TimeCategory.init(rawValue:)) else {
                throw ToolWriteError("category must be one of \(TimeCategory.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            return .setAvailabilityRule(AvailabilityRuleDraft(match: match, value: value, category: category))
        case "add_activity_idea":
            let title = try a.requiredString("title")
            guard title.count <= ActivityIdea.titleLimit else { throw ToolWriteError("title may be at most \(ActivityIdea.titleLimit) characters.") }
            guard let minutes = a.int("minutes"), ActivityIdea.minutesRange.contains(minutes) else {
                throw ToolWriteError("minutes must be a whole number from \(ActivityIdea.minutesRange.lowerBound) to \(ActivityIdea.minutesRange.upperBound).")
            }
            guard let category = a.string("category").flatMap(ActivityIdea.Category.init(rawValue:)) else {
                throw ToolWriteError("category must be one of \(ActivityIdea.Category.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            var times: [ActivityIdea.TimeOfDay] = []
            for raw in a.strings("times") ?? [] {
                guard let time = ActivityIdea.TimeOfDay(rawValue: raw) else {
                    throw ToolWriteError("times may only contain morning, midday, afternoon and evening.")
                }
                if !times.contains(time) { times.append(time) }
            }
            return .addActivityIdea(ActivityIdeaDraft(title: title, minutes: minutes, category: category, times: times,
                                                      freeDaysOnly: a.bool("freeDaysOnly") ?? false))
        case "rate_free_time":
            // Same rules as rate_free_time in backend/src/mcp/freeTime.ts.
            let items = a.value("ratings")?.arrayValue ?? []
            guard (1...FreeTimeRatingDraft.maxPerCall).contains(items.count) else {
                throw ToolWriteError("ratings must list 1 to \(FreeTimeRatingDraft.maxPerCall) activities.")
            }
            var drafts: [FreeTimeRatingDraft] = []
            var seen = Set<String>()
            for (index, item) in items.enumerated() {
                guard let raw = item["activity"]?.stringValue, let activity = try? FreeTimeLog.validatedActivity(raw) else {
                    throw ToolWriteError("ratings[\(index)].activity must have 1 to \(FreeTimeLog.activityLimit) characters.")
                }
                guard let rating = item["rating"]?.stringValue.flatMap(FreeTimeRating.init(rawValue:)) else {
                    throw ToolWriteError("ratings[\(index)].rating must be productive, neutral or unproductive.")
                }
                let reason = FreeTimeLog.collapsed(item["reason"]?.stringValue ?? "")
                guard reason.count <= FreeTimeProfile.reasonLimit else {
                    throw ToolWriteError("ratings[\(index)].reason may be at most \(FreeTimeProfile.reasonLimit) characters.")
                }
                guard seen.insert(FreeTimeLog.key(activity)).inserted else {
                    throw ToolWriteError("“\(activity)” is listed twice.")
                }
                drafts.append(FreeTimeRatingDraft(activity: activity, rating: rating, reason: reason))
            }
            return .rateFreeTime(drafts)
        case "log_free_time":
            // Same rules as checkLogFreeTime in backend/src/mcp/freeTime.ts; the day is checked
            // against today where the write is applied.
            guard let day = try a.day("date") else { throw ToolWriteError("date is required.") }
            guard let raw = a.value("activity")?.stringValue, let activity = try? FreeTimeLog.validatedActivity(raw) else {
                throw ToolWriteError("activity must have 1 to \(FreeTimeLog.activityLimit) characters.")
            }
            guard let minutes = a.int("minutes"), FreeTimeLog.minutesRange.contains(minutes) else {
                throw ToolWriteError("minutes must be a whole number from \(FreeTimeLog.minutesRange.lowerBound) to \(FreeTimeLog.minutesRange.upperBound).")
            }
            return .logFreeTime(FreeTimeLogDraft(day: day, activity: activity, minutes: minutes))
        case "draft_email":
            // Same rules as checkDraftEmail in backend/src/mcp/mail.ts.
            let replyTo = a.string("replyTo")
            let to = try a.recipients("to")
            let cc = try a.recipients("cc")
            let subject = a.string("subject")
            if let subject, EmailDraftRequest.hasControlCharacters(subject) { throw ToolWriteError("subject must be one line.") }
            guard let body = a.value("body")?.stringValue, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ToolWriteError("body is required.")
            }
            if replyTo == nil {
                guard !to.isEmpty else { throw ToolWriteError("to is required unless replyTo is set.") }
                guard subject != nil else { throw ToolWriteError("subject is required unless replyTo is set.") }
            }
            return .draftEmail(EmailDraftRequest(replyTo: replyTo, to: to, cc: cc, subject: subject, body: body, from: a.string("from"),
                                                 note: a.string("note")))
        case "request_deletion":
            return .requestDeletion(DeletionRequest(entityType: try a.requiredString("entityType"), id: try a.requiredString("id"),
                                                    reason: a.string("reason")))
        default:
            throw ToolWriteError("\(toolName) is not a write tool.")
        }
    }

    private struct Reader {
        let values: [String: JSONValue]
        let calendar: Calendar

        func value(_ key: String) -> JSONValue? {
            guard let v = values[key], !v.isNull else { return nil }
            return v
        }

        func string(_ key: String) -> String? {
            guard let text = value(key)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text
        }

        func requiredString(_ key: String) throws -> String {
            guard let text = string(key) else { throw ToolWriteError("\(key) is required.") }
            return text
        }

        func bool(_ key: String) -> Bool? { value(key)?.boolValue }

        /// Email addresses, each once (`MailAddress.recipient`).
        func recipients(_ key: String) throws -> [MailAddress] {
            var result: [MailAddress] = []
            for (index, item) in (value(key)?.arrayValue ?? []).enumerated() {
                guard let address = item.stringValue.flatMap(MailAddress.recipient) else {
                    throw ToolWriteError("\(key)[\(index)] is not an email address Life OS can send to.")
                }
                if !result.contains(where: { $0.email.lowercased() == address.email.lowercased() }) { result.append(address) }
            }
            return result
        }

        /// Untrimmed-to-nil text: "" clears (used for notes).
        func rawString(_ key: String) -> String? {
            value(key)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// Absent: nil. Explicit null: .some(nil).
        func nullable(_ key: String) -> String?? {
            guard let raw = values[key] else { return nil }
            return raw.isNull ? .some(nil) : .some(raw.stringValue)
        }

        func nullableDouble(_ key: String) -> Double?? {
            guard let raw = values[key] else { return nil }
            return raw.isNull ? .some(nil) : .some(raw.doubleValue)
        }

        func customFields(_ key: String, required: Bool = true) throws -> [CustomField] {
            guard let raw = value(key)?.arrayValue else {
                if required { throw ToolWriteError("\(key) is required.") }
                return []
            }
            return try raw.enumerated().map { index, item in
                guard let id = item["id"]?.stringValue, let name = item["name"]?.stringValue,
                      let type = item["type"]?.stringValue.flatMap(CustomFieldType.init(rawValue:)) else {
                    throw ToolWriteError("\(key)[\(index)] needs id, name and type.")
                }
                return CustomField(id: id, name: name, type: type, unit: item["unit"]?.stringValue,
                                   choices: item["choices"]?.arrayValue?.compactMap(\.stringValue) ?? [],
                                   isRequired: item["required"]?.boolValue ?? false,
                                   minimum: item["minimum"]?.doubleValue, maximum: item["maximum"]?.doubleValue)
            }
        }

        func fieldUpdates() -> [CustomFieldUpdate] {
            (value("updateFields")?.arrayValue ?? []).compactMap { item in
                guard let object = item.objectValue, let id = object["id"]?.stringValue else { return nil }
                func optional(_ key: String) -> JSONValue?? {
                    guard let raw = object[key] else { return nil }
                    return raw.isNull ? .some(nil) : .some(raw)
                }
                return CustomFieldUpdate(
                    id: id, name: object["name"]?.stringValue,
                    unit: optional("unit").map { $0?.stringValue }, choices: object["choices"]?.arrayValue?.compactMap(\.stringValue),
                    isRequired: object["required"]?.boolValue,
                    minimum: optional("minimum").map { $0?.doubleValue }, maximum: optional("maximum").map { $0?.doubleValue })
            }
        }

        /// `YYYY-MM-DD` (noon that day) or a date-time with offset.
        func entryDate(_ key: String) throws -> Date? {
            guard let raw = value(key) else { return nil }
            if let text = raw.stringValue, text.count == 10, let day = DayMath.parseDayKey(text, calendar: calendar) {
                return DayMath.date(on: day, minutesSinceMidnight: 12 * 60, calendar: calendar)
            }
            if let date = Self.parseDateTime(raw.stringValue, calendar: calendar) { return date }
            throw ToolWriteError("\(key) must be YYYY-MM-DD or an ISO 8601 date-time with offset.")
        }
        func int(_ key: String) -> Int? { value(key)?.intValue }
        func double(_ key: String) -> Double? { value(key)?.doubleValue }
        func strings(_ key: String) -> [String]? {
            value(key)?.arrayValue?.compactMap { $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }

        func dateTime(_ key: String, required: Bool = false) throws -> Date? {
            guard let raw = value(key) else {
                if required { throw ToolWriteError("\(key) is required.") }
                return nil
            }
            guard let date = Self.parseDateTime(raw.stringValue, calendar: calendar) else {
                throw ToolWriteError("\(key) must be an ISO 8601 date-time with a time zone offset.")
            }
            return date
        }

        func day(_ key: String) throws -> Date? {
            guard let raw = value(key) else { return nil }
            guard let text = raw.stringValue, text.count == 10, let date = DayMath.parseDayKey(text, calendar: calendar) else {
                throw ToolWriteError("\(key) must be a date like 2026-03-01.")
            }
            return date
        }

        /// `YYYY-MM-DD` (all-day) or a date-time with offset. Explicit null clears the due date.
        func due(_ key: String) throws -> (date: Date?, hasTime: Bool)? {
            guard let raw = values[key] else { return nil }
            if raw.isNull { return (nil, false) }
            if let text = raw.stringValue, text.count == 10, let date = DayMath.parseDayKey(text, calendar: calendar) {
                return (date, false)
            }
            if let date = Self.parseDateTime(raw.stringValue, calendar: calendar) { return (date, true) }
            throw ToolWriteError("\(key) must be YYYY-MM-DD or an ISO 8601 date-time with offset.")
        }

        func schedule() throws -> HabitSchedule? {
            guard let object = value("schedule")?.objectValue else { return nil }
            switch object["type"]?.stringValue {
            case "daily":
                return .daily
            case "weekdays":
                let days = Set(object["weekdays"]?.arrayValue?.compactMap(\.intValue).filter { (1...7).contains($0) } ?? [])
                guard !days.isEmpty else { throw ToolWriteError("schedule.weekdays is required when schedule.type is weekdays.") }
                return .weekdays(days)
            case "timesPerWeek":
                guard let n = object["timesPerWeek"]?.intValue, (1...7).contains(n) else {
                    throw ToolWriteError("schedule.timesPerWeek is required when schedule.type is timesPerWeek.")
                }
                return .timesPerWeek(n)
            default:
                throw ToolWriteError("schedule.type must be daily, weekdays or timesPerWeek.")
            }
        }

        func blocks() throws -> [PlannedBlock] {
            let raw = value("blocks")?.arrayValue ?? []
            guard !raw.isEmpty else { throw ToolWriteError("blocks must contain at least one block.") }
            var blocks: [PlannedBlock] = []
            for (index, item) in raw.enumerated() {
                guard let title = item["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
                      let start = Self.parseDateTime(item["start"]?.stringValue, calendar: calendar),
                      let end = Self.parseDateTime(item["end"]?.stringValue, calendar: calendar), end > start else {
                    throw ToolWriteError("blocks[\(index)] needs a start before its end (ISO 8601 with offset).")
                }
                let kind = TimeBlockKind(rawValue: item["kind"]?.stringValue ?? "") ?? .task
                let taskID = item["taskId"]?.stringValue.flatMap(UUID.init(uuidString:))
                blocks.append(PlannedBlock(title: title, interval: DateInterval(start: start, end: end), kind: kind, taskID: taskID))
            }
            let sorted = blocks.sorted { $0.interval.start < $1.interval.start }
            for i in sorted.indices.dropFirst() where sorted[i].interval.start < sorted[i - 1].interval.end {
                throw ToolWriteError("Plan blocks must not overlap.")
            }
            return sorted
        }

        static func parseDateTime(_ text: String?, calendar: Calendar) -> Date? {
            guard let text, text.count > 10, text.contains("T") else { return nil }
            let zone = text.suffix(6)
            guard text.hasSuffix("Z") || ((zone.first == "+" || zone.first == "-") && zone.dropFirst(3).first == ":") else { return nil }
            return ISODate.parse(text, calendar: calendar)
        }
    }
}

public extension ToolWrite {
    /// One-line, human-readable description for approval cards and the activity log.
    func summary(calendar: Calendar) -> String {
        let day = Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: calendar.timeZone)
        let time = Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: calendar.timeZone)
        switch self {
        case .createEvent(let e):
            return "Add “\(e.title)” on \(e.start.formatted(e.isAllDay ? day : time))" + (e.destination == .apple ? " to Apple Calendar" : "")
        case .updateEvent(let p):
            return "Change event" + (p.title.map { " to “\($0)”" } ?? "") + (p.start.map { ", starting \($0.formatted(time))" } ?? "")
        case .createTask(let t):
            return "Add task “\(t.title)”" + (t.dueDate.map { ", due \($0.formatted(t.dueHasTime ? time : day))" } ?? "")
        case .updateTask(let p):
            return "Update task" + (p.title.map { " “\($0)”" } ?? "")
        case .completeTask:
            return "Mark task as done"
        case .createHabit(let h):
            return "Add habit “\(h.name)” (\(h.schedule.summary.lowercased()))"
        case .updateHabit(let p):
            return p.isArchived == true ? "Archive habit" : "Update habit" + (p.name.map { " “\($0)”" } ?? "")
        case .createJournalEntry(let j):
            return "Add journal entry for \(j.day.formatted(day))"
        case .updateJournalEntry:
            return "Update journal entry"
        case .addCollectionItem(let i):
            return (i.isWishlist ? "Add to wishlist: “" : "Add to collection: “") + i.name + "”"
        case .updateCollectionItem(let p):
            return "Update collection item" + (p.name.map { " “\($0)”" } ?? "")
        case .createNote(let n):
            return "Add \(n.kind.title.lowercased()) “\(n.title)”"
        case .updateNote(let p):
            return "Update note" + (p.title.map { " “\($0)”" } ?? "")
        case .createGoal(let g):
            return "Add goal “\(g.title)”" + (g.milestones.isEmpty ? "" : " with \(g.milestones.count) milestones")
        case .updateGoal(let p):
            if p.completeMilestoneID != nil { return "Complete a goal milestone" }
            return "Update goal" + (p.progress.map { " to \(Int(($0 * 100).rounded())) %" } ?? "")
        case .setDailyPlan(let plan):
            return (plan.replacesExisting ? "Replace plan for " : "Plan ") + plan.day.formatted(day) + " (\(plan.blocks.count) blocks)"
        case .createCustomModule(let d):
            return "Create module “\(d.name)”"
        case .updateCustomModule:
            return "Change a module"
        case .addCustomEntry:
            return "Add a module entry"
        case .updateCustomEntry:
            return "Update a module entry"
        case .updateAppLayout(let patch):
            return patch.summary
        case .setAvailabilityRule(let r):
            let rule = AvailabilityRule(match: r.match, value: r.value, category: r.category, origin: .claude, createdAt: Date())
            return "\(rule.summary): \(r.category.title.lowercased())"
        case .addActivityIdea(let i):
            return "Add idea “\(i.title)” (\(ActivityIdea.duration(i.minutes)))"
        case .rateFreeTime(let ratings):
            let listed = ratings.prefix(3).map { "\($0.activity) \($0.rating.title.lowercased())" }.joined(separator: ", ")
            return "Rate free time: " + listed + (ratings.count > 3 ? " and \(ratings.count - 3) more" : "")
        case .logFreeTime(let l):
            return "Log free time: \(l.activity), \(FreeTimeLog.duration(l.minutes)) on \(l.day.formatted(day))"
        case .draftEmail(let d):
            let first = d.to.first.map { $0.name.isEmpty ? $0.email : $0.name }
            if d.replyTo != nil { return "Draft a reply" + (first.map { " to \($0)" } ?? "") }
            return "Draft an email" + (first.map { " to \($0)" } ?? "") + (d.subject.map { ": “\($0)”" } ?? "")
        case .requestDeletion(let r):
            return "Delete \(r.entityType.replacingOccurrences(of: "_", with: " "))" + (r.reason.map { " — \($0)" } ?? "")
        }
    }
}
