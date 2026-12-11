import Foundation

/// Sections of the Home dashboard.
public enum DashboardSection: String, CaseIterable, Codable, Sendable, Identifiable {
    case todayOverview
    case agenda
    /// The day planner's suggestions for free time today.
    case dayIdeas
    case tasks
    /// Mail that waits for the user's reply (only when a mailbox is connected).
    case replies
    case habits
    case myModules
    case sleep
    case goals
    case focus
    case dailyProgress
    case quickActions
    case journalPrompt

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .todayOverview: "Today"
        case .agenda: "Agenda"
        case .dayIdeas: "Ideas for today"
        case .tasks: "Tasks"
        case .replies: "Waiting for your reply"
        case .habits: "Habits"
        case .myModules: "My modules"
        case .sleep: "Sleep"
        case .goals: "Goals"
        case .focus: "Focus"
        case .dailyProgress: "Daily Progress"
        case .quickActions: "Quick Actions"
        case .journalPrompt: "Journal"
        }
    }
}

/// User-customisable order and visibility of dashboard sections.
public struct DashboardLayout: Codable, Hashable, Sendable {
    public private(set) var order: [DashboardSection]
    public private(set) var hidden: Set<DashboardSection>

    static let defaultOrder: [DashboardSection] = [
        .todayOverview, .quickActions, .agenda, .dayIdeas, .tasks, .replies, .habits, .myModules, .dailyProgress, .sleep, .focus, .goals,
        .journalPrompt,
    ]

    public static let `default` = DashboardLayout(order: defaultOrder, hidden: [])

    public init(order: [DashboardSection], hidden: Set<DashboardSection>) {
        self.order = order
        self.hidden = hidden
        normalize()
    }

    public var visibleSections: [DashboardSection] { order.filter { !hidden.contains($0) } }

    public func isVisible(_ section: DashboardSection) -> Bool { !hidden.contains(section) }

    public mutating func setVisible(_ section: DashboardSection, _ visible: Bool) {
        if visible { hidden.remove(section) } else { hidden.insert(section) }
    }

    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.sorted().map { order[$0] }
        var remaining = order.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let removedBefore = source.filter { $0 < destination }.count
        let insertAt = min(max(0, destination - removedBefore), remaining.count)
        remaining.insert(contentsOf: moving, at: insertAt)
        order = remaining
    }

    public mutating func reset() { self = .default }

    /// Ensures every known section appears exactly once (duplicates removed). Sections added by
    /// an app update go right after the card they follow by default, or last.
    mutating func normalize() {
        var seen = Set<DashboardSection>()
        order = order.filter { seen.insert($0).inserted }
        for section in DashboardSection.allCases where !seen.contains(section) {
            let defaults = Self.defaultOrder
            if let index = defaults.firstIndex(of: section),
               let previous = defaults[..<index].last(where: { seen.contains($0) }),
               let position = order.firstIndex(of: previous) {
                order.insert(section, at: position + 1)
            } else {
                order.append(section)
            }
            seen.insert(section)
        }
    }

    // Tolerant decoding: unknown section names (from a newer app version) are ignored.
    private enum CodingKeys: String, CodingKey { case order, hidden }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawOrder = try container.decodeIfPresent([String].self, forKey: .order) ?? []
        let rawHidden = try container.decodeIfPresent([String].self, forKey: .hidden) ?? []
        self.init(order: rawOrder.compactMap(DashboardSection.init(rawValue:)),
                  hidden: Set(rawHidden.compactMap(DashboardSection.init(rawValue:))))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(order.map(\.rawValue), forKey: .order)
        try container.encode(hidden.map(\.rawValue).sorted(), forKey: .hidden)
    }
}

/// App modules (used for navigation, permissions, deep links).
public enum AppModule: String, CaseIterable, Codable, Sendable, Identifiable {
    case home, planner, tasks, journal, health, habits, collector, knowledge, goals, focus, insights, modules, travel, screenTime, settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .home: "Home"
        case .planner: "Planner"
        case .tasks: "Tasks"
        case .journal: "Journal"
        case .health: "Health"
        case .habits: "Habits"
        case .collector: "Collector"
        case .knowledge: "Knowledge"
        case .goals: "Goals"
        case .focus: "Focus"
        case .insights: "Insights"
        case .modules: "My modules"
        case .travel: "Travel"
        case .screenTime: "Screen time"
        case .settings: "Settings"
        }
    }

    public var symbol: String {
        switch self {
        case .home: "square.grid.2x2"
        case .planner: "calendar"
        case .tasks: "checklist"
        case .journal: "book.closed"
        case .health: "heart"
        case .habits: "circle.dashed"
        case .collector: "archivebox"
        case .knowledge: "books.vertical"
        case .goals: "flag"
        case .focus: "timer"
        case .insights: "chart.xyaxis.line"
        case .modules: "square.stack"
        case .travel: "tram"
        case .screenTime: "hourglass"
        case .settings: "gearshape"
        }
    }
}

/// Which modules occupy the tab bar. Home is always first, More always last.
public struct TabConfiguration: Codable, Hashable, Sendable {
    public static let slotCount = 3
    public static let `default` = TabConfiguration(primary: [.planner, .tasks, .journal])

    public private(set) var primary: [AppModule]

    public init(primary: [AppModule]) {
        var seen = Set<AppModule>()
        let allowed = primary.filter { $0 != .home && $0 != .settings && seen.insert($0).inserted }
        var result = Array(allowed.prefix(Self.slotCount))
        for fallback in Self.defaultFallbacks where result.count < Self.slotCount && !result.contains(fallback) {
            result.append(fallback)
        }
        self.primary = result
    }

    private static let defaultFallbacks: [AppModule] = [.planner, .tasks, .journal, .habits, .focus]

    private enum CodingKeys: String, CodingKey { case primary }

    /// Skips modules this version no longer has (such as the removed Assistant) and applies
    /// the same rules as `init(primary:)`.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.container(keyedBy: CodingKeys.self).decode([String].self, forKey: .primary)
        self.init(primary: raw.compactMap(AppModule.init(rawValue:)))
    }

    /// Modules listed under "More", in canonical order.
    public var moreModules: [AppModule] {
        AppModule.allCases.filter { $0 != .home && !primary.contains($0) }
    }
}

/// Greeting period derived from the local time.
public enum GreetingPeriod: String, Sendable {
    case morning, afternoon, evening, night

    public init(date: Date, calendar: Calendar) {
        switch calendar.component(.hour, from: date) {
        case 5..<12: self = .morning
        case 12..<17: self = .afternoon
        case 17..<22: self = .evening
        default: self = .night
        }
    }

    public func greeting(name: String?) -> String {
        let base: String
        switch self {
        case .morning: base = "Good morning"
        case .afternoon: base = "Good afternoon"
        case .evening: base = "Good evening"
        case .night: base = "Good night"
        }
        guard let name, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return base }
        return "\(base), \(name)"
    }
}
