import Foundation

public enum TaskPriority: Int, Codable, CaseIterable, Comparable, Sendable {
    case none = 0, low = 1, medium = 2, high = 3

    public static func < (lhs: TaskPriority, rhs: TaskPriority) -> Bool { lhs.rawValue < rhs.rawValue }

    public init(name: String) {
        switch name.lowercased() {
        case "low": self = .low
        case "medium": self = .medium
        case "high": self = .high
        default: self = .none
        }
    }

    public var name: String {
        switch self {
        case .none: "none"
        case .low: "low"
        case .medium: "medium"
        case .high: "high"
        }
    }
}

/// Value representation of a task used by all task logic.
public struct TaskSnapshot: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var title: String
    public var notes: String
    public var priority: TaskPriority
    public var dueDate: Date?
    /// When false, `dueDate` is a whole day (start of day).
    public var dueHasTime: Bool
    public var scheduledStart: Date?
    public var estimatedMinutes: Int?
    public var isCompleted: Bool
    public var completedAt: Date?
    public var tags: [String]
    public var listID: UUID?
    public var listName: String?
    public var goalID: UUID?
    public var createdAt: Date
    public var isFlexible: Bool
    public var recurrence: RecurrenceRule?
    public var subtaskCount: Int
    public var completedSubtaskCount: Int
    /// Start of the task's time frame (a whole day): it can be done from this day on and is due
    /// by `dueDate` ("between Monday and Friday"). nil = no start.
    public var notBefore: Date?

    public init(id: UUID = UUID(), title: String, notes: String = "", priority: TaskPriority = .none,
                dueDate: Date? = nil, dueHasTime: Bool = false, scheduledStart: Date? = nil,
                estimatedMinutes: Int? = nil, isCompleted: Bool = false, completedAt: Date? = nil,
                tags: [String] = [], listID: UUID? = nil, listName: String? = nil, goalID: UUID? = nil,
                createdAt: Date = Date(), isFlexible: Bool = false, recurrence: RecurrenceRule? = nil,
                subtaskCount: Int = 0, completedSubtaskCount: Int = 0, notBefore: Date? = nil) {
        self.id = id
        self.title = title
        self.notes = notes
        self.priority = priority
        self.dueDate = dueDate
        self.dueHasTime = dueHasTime
        self.scheduledStart = scheduledStart
        self.estimatedMinutes = estimatedMinutes
        self.isCompleted = isCompleted
        self.completedAt = completedAt
        self.tags = tags
        self.listID = listID
        self.listName = listName
        self.goalID = goalID
        self.createdAt = createdAt
        self.isFlexible = isFlexible
        self.recurrence = recurrence
        self.subtaskCount = subtaskCount
        self.completedSubtaskCount = completedSubtaskCount
        self.notBefore = notBefore
    }

    /// The time frame has started (or the task has none).
    public func hasStarted(on day: Date, calendar: Calendar) -> Bool {
        guard let notBefore else { return true }
        return calendar.startOfDay(for: notBefore) <= calendar.startOfDay(for: day)
    }

    /// Open, inside its time frame on `day` and not due yet: it can be done today.
    public func isInWindow(on day: Date, calendar: Calendar) -> Bool {
        guard !isCompleted, notBefore != nil, hasStarted(on: day, calendar: calendar) else { return false }
        guard let due = dueDate else { return true }
        return calendar.startOfDay(for: due) >= calendar.startOfDay(for: day)
    }

    /// Overdue: open and the due day has passed (or the due time has passed, for timed tasks).
    public func isOverdue(now: Date, calendar: Calendar) -> Bool {
        guard !isCompleted, let due = dueDate else { return false }
        if dueHasTime { return due < now }
        return calendar.startOfDay(for: due) < calendar.startOfDay(for: now)
    }

    public func isDue(on day: Date, calendar: Calendar) -> Bool {
        guard let due = dueDate else { return false }
        return calendar.isDate(due, inSameDayAs: day)
    }

    public func isScheduled(on day: Date, calendar: Calendar) -> Bool {
        guard let start = scheduledStart else { return false }
        return calendar.isDate(start, inSameDayAs: day)
    }
}

public enum TaskView: String, CaseIterable, Codable, Sendable {
    case today, upcoming, scheduled, overdue, completed, all
}

public enum TaskSort: String, CaseIterable, Codable, Sendable {
    /// Overdue first, then by date, priority, creation.
    case smart
    case dueDate
    case priority
    case title
    case created
}

/// Filters and sorts tasks for every task view and for search.
public struct TaskQuery: Hashable, Sendable {
    public var view: TaskView
    public var searchText: String
    public var tags: Set<String>
    public var listID: UUID?
    public var minimumPriority: TaskPriority
    public var sort: TaskSort

    public init(view: TaskView = .today, searchText: String = "", tags: Set<String> = [], listID: UUID? = nil,
                minimumPriority: TaskPriority = .none, sort: TaskSort = .smart) {
        self.view = view
        self.searchText = searchText
        self.tags = tags
        self.listID = listID
        self.minimumPriority = minimumPriority
        self.sort = sort
    }

    public func apply(to tasks: [TaskSnapshot], now: Date, calendar: Calendar) -> [TaskSnapshot] {
        let today = DayMath.dayInterval(containing: now, calendar: calendar)
        let filtered = tasks.filter { task in
            guard Self.matchesView(task, view: view, now: now, today: today, calendar: calendar) else { return false }
            if let listID, task.listID != listID { return false }
            if task.priority < minimumPriority { return false }
            if !tags.isEmpty {
                let normalized = Set(task.tags.map(TextSearch.normalize))
                if !tags.map(TextSearch.normalize).allSatisfy(normalized.contains) { return false }
            }
            if !searchText.isEmpty {
                return TextSearch.matches(searchText, fields: [task.title, task.notes, task.listName] + task.tags)
            }
            return true
        }
        return Self.sorted(filtered, by: view == .completed ? .created : sort, view: view, now: now, calendar: calendar)
    }

    static func matchesView(_ task: TaskSnapshot, view: TaskView, now: Date, today: DateInterval, calendar: Calendar) -> Bool {
        switch view {
        case .today:
            guard !task.isCompleted else {
                // Keep tasks completed today visible (struck through) in Today.
                if let completedAt = task.completedAt { return today.contains(completedAt) && (task.dueDate.map { $0 < today.end } ?? true) }
                return false
            }
            if let due = task.dueDate, due < today.end { return true }
            if let start = task.scheduledStart, today.contains(start) { return true }
            // Inside its time frame ("between Monday and Friday"): it can be done today.
            if task.isInWindow(on: today.start, calendar: calendar) { return true }
            return false
        case .upcoming:
            guard !task.isCompleted else { return false }
            if task.isInWindow(on: today.start, calendar: calendar) { return false }
            if let due = task.dueDate, due >= today.end { return true }
            if task.dueDate == nil, let notBefore = task.notBefore, notBefore >= today.end { return true }
            if task.dueDate == nil, let start = task.scheduledStart, start >= today.end { return true }
            return false
        case .scheduled:
            return !task.isCompleted && task.scheduledStart != nil
        case .overdue:
            return task.isOverdue(now: now, calendar: calendar)
        case .completed:
            return task.isCompleted
        case .all:
            return true
        }
    }

    static func sorted(_ tasks: [TaskSnapshot], by sort: TaskSort, view: TaskView, now: Date, calendar: Calendar) -> [TaskSnapshot] {
        tasks.sorted { a, b in
            if view != .completed && a.isCompleted != b.isCompleted { return !a.isCompleted }
            switch sort {
            case .smart:
                let ao = a.isOverdue(now: now, calendar: calendar), bo = b.isOverdue(now: now, calendar: calendar)
                if ao != bo { return ao }
                let ad = a.scheduledStart ?? a.dueDate, bd = b.scheduledStart ?? b.dueDate
                if let ad, let bd, ad != bd { return ad < bd }
                if (ad == nil) != (bd == nil) { return ad != nil }
                if a.priority != b.priority { return a.priority > b.priority }
                return a.createdAt < b.createdAt
            case .dueDate:
                switch (a.dueDate, b.dueDate) {
                case let (x?, y?) where x != y: return x < y
                case (nil, _?): return false
                case (_?, nil): return true
                default: return a.createdAt < b.createdAt
                }
            case .priority:
                if a.priority != b.priority { return a.priority > b.priority }
                return (a.dueDate ?? .distantFuture) < (b.dueDate ?? .distantFuture)
            case .title:
                return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            case .created:
                if view == .completed { return (a.completedAt ?? a.createdAt) > (b.completedAt ?? b.createdAt) }
                return a.createdAt > b.createdAt
            }
        }
    }
}

/// Progress of the current day: tasks due/scheduled today and how many are done.
public struct DailyTaskProgress: Equatable, Sendable, Codable {
    public var total: Int
    public var completed: Int
    public var fraction: Double { total == 0 ? 0 : Double(completed) / Double(total) }

    public init(total: Int, completed: Int) {
        self.total = total
        self.completed = completed
    }

    public static func compute(tasks: [TaskSnapshot], now: Date, calendar: Calendar) -> DailyTaskProgress {
        let relevant = TaskQuery(view: .today).apply(to: tasks, now: now, calendar: calendar)
        return DailyTaskProgress(total: relevant.count, completed: relevant.filter(\.isCompleted).count)
    }
}
