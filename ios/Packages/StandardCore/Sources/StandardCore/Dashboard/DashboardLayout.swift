import Foundation

/// Sections of the Home dashboard.
public enum DashboardSection: String, CaseIterable, Codable, Sendable, Identifiable {
    case todayOverview
    /// The weather where the user is (or for the place they chose), now and the next hours.
    case weather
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
    /// The screen time logged today against the daily goal.
    case screenTime
    /// This week's free time and how much of it was unproductive.
    case freeTime
    /// The time on flip cards; opens standby.
    case flipClock

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .todayOverview: "Today"
        case .weather: "Weather"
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
        case .screenTime: "Screen time"
        case .freeTime: "Free time"
        case .flipClock: "Flip clock"
        }
    }

    /// One line for the widget gallery.
    public var summary: String {
        switch self {
        case .todayOverview: "Open tasks and what is next."
        case .weather: "The weather where you are, now and in the next hours."
        case .agenda: "Today's appointments and time blocks."
        case .dayIdeas: "Ideas for the free time in your day."
        case .tasks: "What is due today."
        case .replies: "Mail that waits for your reply."
        case .habits: "Tick off today's habits."
        case .myModules: "Your own trackers."
        case .sleep: "Last night and the weekly average."
        case .goals: "Progress on your active goals."
        case .focus: "Start a focus timer."
        case .dailyProgress: "Tasks and habits done today."
        case .quickActions: "Add a task, write, focus or plan."
        case .journalPrompt: "Today's journal prompt."
        case .screenTime: "Today's screen time against your goal."
        case .freeTime: "This week's free time and how much was unproductive."
        case .flipClock: "The time on flip cards. Tap for full screen."
        }
    }

    public var symbol: String {
        switch self {
        case .todayOverview: "sun.max"
        case .weather: "cloud.sun"
        case .agenda: "calendar"
        case .dayIdeas: "lightbulb"
        case .tasks: "checklist"
        case .replies: "envelope"
        case .habits: "circle.dashed"
        case .myModules: "square.grid.2x2"
        case .sleep: "bed.double"
        case .goals: "target"
        case .focus: "timer"
        case .dailyProgress: "chart.pie"
        case .quickActions: "bolt"
        case .journalPrompt: "book"
        case .screenTime: "hourglass"
        case .freeTime: AppModule.freeTime.symbol
        case .flipClock: "clock"
        }
    }

    /// The sizes the card comes in on Home.
    public var sizes: [HomeCardSize] {
        switch self {
        case .todayOverview, .weather, .habits, .sleep, .focus, .dailyProgress, .screenTime, .freeTime, .flipClock: [.small, .wide]
        case .agenda, .dayIdeas, .tasks, .replies, .myModules, .goals, .quickActions, .journalPrompt: [.wide]
        }
    }

    public var defaultSize: HomeCardSize {
        switch self {
        case .screenTime, .freeTime, .flipClock: .small
        default: .wide
        }
    }

    /// Cards that are only on Home once the user adds them; the others are there from the start.
    public static let offByDefault: Set<DashboardSection> = [.screenTime, .freeTime, .flipClock]
}

/// How Home puts cards in rows: a wide card has a row to itself, small cards share one two by
/// two, in the user's order; a small card without a neighbour keeps the left half. With
/// `pairingSmall` false (the largest text sizes) every card gets a row of its own.
public enum HomeRows {
    /// The indices of `sizes`, row by row.
    public static func group(_ sizes: [HomeCardSize], pairingSmall: Bool) -> [[Int]] {
        var rows: [[Int]] = []
        var waiting: Int?
        for (index, size) in sizes.enumerated() {
            if pairingSmall, size == .small {
                if let first = waiting {
                    rows.append([first, index])
                    waiting = nil
                } else {
                    waiting = index
                }
            } else {
                if let first = waiting { rows.append([first]) }
                waiting = nil
                rows.append([index])
            }
        }
        if let first = waiting { rows.append([first]) }
        return rows
    }
}

/// How much room a card takes on Home: half the width, like a small widget, or all of it.
public enum HomeCardSize: String, Codable, CaseIterable, Sendable {
    case small, wide

    public var title: String {
        switch self {
        case .small: "Small"
        case .wide: "Wide"
        }
    }
}

/// User-customisable order, visibility and size of dashboard sections.
public struct DashboardLayout: Codable, Hashable, Sendable {
    public private(set) var order: [DashboardSection]
    public private(set) var hidden: Set<DashboardSection>
    /// Sizes the user chose; a card that is not listed has its default size.
    public private(set) var sizes: [DashboardSection: HomeCardSize]

    static let defaultOrder: [DashboardSection] = [
        .todayOverview, .weather, .quickActions, .agenda, .dayIdeas, .tasks, .replies, .habits, .myModules, .dailyProgress, .sleep, .focus, .goals,
        .journalPrompt, .screenTime, .freeTime, .flipClock,
    ]

    public static let `default` = DashboardLayout(order: defaultOrder, hidden: DashboardSection.offByDefault)

    public init(order: [DashboardSection], hidden: Set<DashboardSection>, sizes: [DashboardSection: HomeCardSize] = [:]) {
        self.order = order
        self.hidden = hidden
        self.sizes = sizes
        normalize()
    }

    public var visibleSections: [DashboardSection] { order.filter { !hidden.contains($0) } }

    /// The cards that are not on Home, in the order the widget gallery lists them.
    public var hiddenSections: [DashboardSection] { DashboardSection.allCases.filter { hidden.contains($0) } }

    public func isVisible(_ section: DashboardSection) -> Bool { !hidden.contains(section) }

    public mutating func setVisible(_ section: DashboardSection, _ visible: Bool) {
        if visible { hidden.remove(section) } else { hidden.insert(section) }
    }

    public func size(of section: DashboardSection) -> HomeCardSize {
        if let size = sizes[section], section.sizes.contains(size) { return size }
        return section.defaultSize
    }

    /// Sets a size the card comes in; any other size is ignored.
    public mutating func setSize(_ size: HomeCardSize, for section: DashboardSection) {
        guard section.sizes.contains(size) else { return }
        sizes[section] = size == section.defaultSize ? nil : size
    }

    /// Puts a card on Home in `size`, above the cards already there, as iOS does with a new widget.
    public mutating func add(_ section: DashboardSection, size: HomeCardSize? = nil) {
        if let size { setSize(size, for: section) }
        guard !isVisible(section) else { return }
        hidden.remove(section)
        order.removeAll { $0 == section }
        let top = order.firstIndex { !hidden.contains($0) } ?? order.count
        order.insert(section, at: top)
    }

    /// The visible cards in Home's rows (see `HomeRows`).
    public func rows(pairingSmall: Bool = true) -> [[DashboardSection]] {
        let visible = visibleSections
        return HomeRows.group(visible.map { size(of: $0) }, pairingSmall: pairingSmall).map { $0.map { visible[$0] } }
    }

    /// Moves `section` to where `target` is (dragging a card over another one on Home).
    public mutating func move(_ section: DashboardSection, to target: DashboardSection) {
        guard section != target, let from = order.firstIndex(of: section), let to = order.firstIndex(of: target) else { return }
        order.remove(at: from)
        order.insert(section, at: to)
    }

    /// Moves a visible card one place up or down among the visible cards (VoiceOver's actions).
    public mutating func shift(_ section: DashboardSection, by offset: Int) {
        let visible = visibleSections
        guard let index = visible.firstIndex(of: section) else { return }
        let target = index + offset
        guard visible.indices.contains(target) else { return }
        move(section, to: visible[target])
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
    /// an app update go right after the card they follow by default, or last; the ones that are
    /// off by default stay hidden until the user adds them.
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
            if DashboardSection.offByDefault.contains(section) { hidden.insert(section) }
            seen.insert(section)
        }
        sizes = sizes.filter { section, size in section.sizes.contains(size) && size != section.defaultSize }
    }

    // Tolerant decoding: unknown section names (from a newer app version) are ignored.
    private enum CodingKeys: String, CodingKey { case order, hidden, sizes }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawOrder = try container.decodeIfPresent([String].self, forKey: .order) ?? []
        let rawHidden = try container.decodeIfPresent([String].self, forKey: .hidden) ?? []
        let rawSizes = (try? container.decodeIfPresent([String: String].self, forKey: .sizes)) ?? [:]
        var sizes: [DashboardSection: HomeCardSize] = [:]
        for (section, size) in rawSizes {
            if let section = DashboardSection(rawValue: section), let size = HomeCardSize(rawValue: size) { sizes[section] = size }
        }
        self.init(order: rawOrder.compactMap(DashboardSection.init(rawValue:)),
                  hidden: Set(rawHidden.compactMap(DashboardSection.init(rawValue:))), sizes: sizes)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(order.map(\.rawValue), forKey: .order)
        try container.encode(hidden.map(\.rawValue).sorted(), forKey: .hidden)
        if !sizes.isEmpty {
            try container.encode(Dictionary(uniqueKeysWithValues: sizes.map { ($0.key.rawValue, $0.value.rawValue) }), forKey: .sizes)
        }
    }
}

/// App modules (used for navigation, permissions, deep links).
public enum AppModule: String, CaseIterable, Codable, Sendable, Identifiable {
    case home, planner, tasks, journal, health, habits, collector, knowledge, goals, focus, freeTime, insights, modules, travel, screenTime, settings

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
        case .freeTime: "Free time"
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
        case .freeTime: "sofa"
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
