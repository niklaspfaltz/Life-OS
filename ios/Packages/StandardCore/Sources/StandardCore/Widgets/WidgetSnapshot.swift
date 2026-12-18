import Foundation

/// Everything widgets need, written by the app to the App Group after each change.
/// Widgets render only from this snapshot (no SwiftData/CloudKit/HealthKit in the extension).
public struct WidgetSnapshot: Codable, Hashable, Sendable {
    public struct Event: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var start: Date
        public var end: Date
        public var isAllDay: Bool
        public var colorHex: String?
        public var location: String?
        public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool, colorHex: String? = nil, location: String? = nil) {
            self.id = id; self.title = title; self.start = start; self.end = end
            self.isAllDay = isAllDay; self.colorHex = colorHex; self.location = location
        }
    }

    public struct TaskItem: Codable, Hashable, Sendable, Identifiable {
        public var id: UUID
        public var title: String
        public var dueDate: Date?
        public var priority: TaskPriority
        public var isCompleted: Bool
        public var isOverdue: Bool
        public init(id: UUID, title: String, dueDate: Date?, priority: TaskPriority, isCompleted: Bool, isOverdue: Bool) {
            self.id = id; self.title = title; self.dueDate = dueDate; self.priority = priority
            self.isCompleted = isCompleted; self.isOverdue = isOverdue
        }
    }

    public struct Habit: Codable, Hashable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        public var symbol: String
        public var colorHex: String?
        public var isDoneToday: Bool
        public var streak: Int
        public init(id: UUID, name: String, symbol: String, colorHex: String?, isDoneToday: Bool, streak: Int) {
            self.id = id; self.name = name; self.symbol = symbol; self.colorHex = colorHex
            self.isDoneToday = isDoneToday; self.streak = streak
        }
    }

    public struct Sleep: Codable, Hashable, Sendable {
        public var lastNightSeconds: TimeInterval?
        public var weekAverageSeconds: TimeInterval?
        public var bedtime: Date?
        public var wakeTime: Date?
        public init(lastNightSeconds: TimeInterval?, weekAverageSeconds: TimeInterval?, bedtime: Date?, wakeTime: Date?) {
            self.lastNightSeconds = lastNightSeconds; self.weekAverageSeconds = weekAverageSeconds
            self.bedtime = bedtime; self.wakeTime = wakeTime
        }
    }

    public struct Goal: Codable, Hashable, Sendable, Identifiable {
        public var id: UUID
        public var title: String
        public var progress: Double
        public var deadline: Date?
        public init(id: UUID, title: String, progress: Double, deadline: Date?) {
            self.id = id; self.title = title; self.progress = progress; self.deadline = deadline
        }
    }

    public struct Journal: Codable, Hashable, Sendable {
        public var hasEntryToday: Bool
        public var streakDays: Int
        public var prompt: String
        public init(hasEntryToday: Bool, streakDays: Int, prompt: String) {
            self.hasEntryToday = hasEntryToday; self.streakDays = streakDays; self.prompt = prompt
        }
    }

    public struct Collector: Codable, Hashable, Sendable {
        public var ownedCount: Int
        public var wishlistCount: Int
        public var featuredName: String?
        public var featuredBrand: String?
        public var featuredItemID: UUID?
        public init(ownedCount: Int, wishlistCount: Int, featuredName: String?, featuredBrand: String?, featuredItemID: UUID?) {
            self.ownedCount = ownedCount; self.wishlistCount = wishlistCount
            self.featuredName = featuredName; self.featuredBrand = featuredBrand; self.featuredItemID = featuredItemID
        }
    }

    public struct Insights: Codable, Hashable, Sendable {
        public var weekTasksCompleted: Int
        public var weekFocusMinutes: Int
        public var weekHabitRate: Double?
        /// Completed tasks per day of the current week (Monday…Sunday or locale order).
        public var dailyCompleted: [Int]
        public init(weekTasksCompleted: Int, weekFocusMinutes: Int, weekHabitRate: Double?, dailyCompleted: [Int]) {
            self.weekTasksCompleted = weekTasksCompleted; self.weekFocusMinutes = weekFocusMinutes
            self.weekHabitRate = weekHabitRate; self.dailyCompleted = dailyCompleted
        }
    }

    public var generatedAt: Date
    public var displayName: String?
    public var events: [Event]
    public var tasks: [TaskItem]
    public var tasksRemainingToday: Int
    public var tasksCompletedToday: Int
    public var habits: [Habit]
    public var sleep: Sleep?
    public var focus: FocusTimerState?
    public var focusMinutesToday: Int
    public var goals: [Goal]
    public var journal: Journal
    public var collector: Collector
    public var insights: Insights
    /// The accent preset the user chose (`AccentPreset` raw value); nil in snapshots written
    /// before the accent could be chosen.
    public var accent: String?

    public init(generatedAt: Date, displayName: String? = nil, events: [Event] = [], tasks: [TaskItem] = [],
                tasksRemainingToday: Int = 0, tasksCompletedToday: Int = 0, habits: [Habit] = [], sleep: Sleep? = nil,
                focus: FocusTimerState? = nil, focusMinutesToday: Int = 0, goals: [Goal] = [],
                journal: Journal = Journal(hasEntryToday: false, streakDays: 0, prompt: "What mattered today?"),
                collector: Collector = Collector(ownedCount: 0, wishlistCount: 0, featuredName: nil, featuredBrand: nil, featuredItemID: nil),
                insights: Insights = Insights(weekTasksCompleted: 0, weekFocusMinutes: 0, weekHabitRate: nil, dailyCompleted: []),
                accent: String? = nil) {
        self.generatedAt = generatedAt
        self.displayName = displayName
        self.events = events
        self.tasks = tasks
        self.tasksRemainingToday = tasksRemainingToday
        self.tasksCompletedToday = tasksCompletedToday
        self.habits = habits
        self.sleep = sleep
        self.focus = focus
        self.focusMinutesToday = focusMinutesToday
        self.goals = goals
        self.journal = journal
        self.collector = collector
        self.insights = insights
        self.accent = accent
    }

    /// The accent to draw with; unknown or missing values fall back to the default.
    public var accentPreset: AccentPreset { accent.flatMap(AccentPreset.init(rawValue:)) ?? .champagne }

    public static let empty = WidgetSnapshot(generatedAt: Date(timeIntervalSince1970: 0))

    /// Combined daily progress across today's tasks and habits (0…1).
    public var dailyProgress: Double {
        let taskTotal = tasksRemainingToday + tasksCompletedToday
        let total = taskTotal + habits.count
        guard total > 0 else { return 0 }
        return Double(tasksCompletedToday + habits.filter(\.isDoneToday).count) / Double(total)
    }

    public func nextEvent(after now: Date) -> Event? {
        events.filter { !$0.isAllDay && $0.end > now }.min { $0.start < $1.start }
    }

    // MARK: Optimistic updates from widget intents

    public func applying(_ action: WidgetIntentAction, now: Date) -> WidgetSnapshot {
        var copy = self
        switch action.kind {
        case .completeTask(let id):
            if let index = copy.tasks.firstIndex(where: { $0.id == id }), !copy.tasks[index].isCompleted {
                copy.tasks[index].isCompleted = true
                copy.tasksRemainingToday = max(0, copy.tasksRemainingToday - 1)
                copy.tasksCompletedToday += 1
            }
        case .toggleHabit(let id):
            if let index = copy.habits.firstIndex(where: { $0.id == id }) {
                copy.habits[index].isDoneToday.toggle()
                copy.habits[index].streak = max(0, copy.habits[index].streak + (copy.habits[index].isDoneToday ? 1 : -1))
            }
        case .startFocus(let minutes):
            var state = FocusTimerState(configuration: FocusConfiguration(mode: .timer, focusMinutes: minutes))
            state.start(now: now)
            copy.focus = state
        case .stopFocus:
            if var state = copy.focus {
                state.stop(now: now)
                copy.focus = state
            }
        }
        return copy
    }
}

/// An action performed in a widget (in the extension process), queued for the app to apply.
public struct WidgetIntentAction: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: Codable, Hashable, Sendable {
        case completeTask(UUID)
        case toggleHabit(UUID)
        case startFocus(minutes: Int)
        case stopFocus
    }

    public var id: UUID
    public var kind: Kind
    public var createdAt: Date
    /// The local day the action refers to (habits are checked off for the day the user saw).
    public var day: Date

    public init(id: UUID = UUID(), kind: Kind, createdAt: Date, day: Date) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.day = day
    }
}

/// Pure logic of the App Group action queue (file I/O lives in StandardData).
public struct WidgetActionQueue: Codable, Hashable, Sendable {
    public private(set) var actions: [WidgetIntentAction]

    public init(actions: [WidgetIntentAction] = []) {
        self.actions = actions
    }

    public mutating func enqueue(_ action: WidgetIntentAction) {
        // Two habit toggles for the same habit and day cancel each other out.
        if case .toggleHabit(let id) = action.kind,
           let index = actions.lastIndex(where: { $0.kind == .toggleHabit(id) && $0.day == action.day }) {
            actions.remove(at: index)
            return
        }
        if case .completeTask(let id) = action.kind, actions.contains(where: { $0.kind == .completeTask(id) }) {
            return
        }
        actions.append(action)
    }

    /// Returns all pending actions in order and clears the queue.
    public mutating func drain() -> [WidgetIntentAction] {
        defer { actions.removeAll() }
        return actions.sorted { $0.createdAt < $1.createdAt }
    }
}
