import Foundation

/// What the user wants their days to be about, chosen at the start (Settings → Planner → Day
/// planner changes it). Ideas of the matching kinds come first, and Home starts with the cards
/// that matter for it.
public enum LifeFocus: String, Codable, CaseIterable, Sendable, Identifiable {
    case fitness, productivity, calm, learning, people, creativity, outdoors, home

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fitness: "Fitness"
        case .productivity: "Productivity"
        case .calm: "Calm"
        case .learning: "Learning"
        case .people: "Friends and family"
        case .creativity: "Creativity"
        case .outdoors: "Outdoors"
        case .home: "Home and order"
        }
    }

    public var summary: String {
        switch self {
        case .fitness: "Workouts, movement and good sleep."
        case .productivity: "Tasks, focus time and a clear plan."
        case .calm: "Rest, journaling and less screen time."
        case .learning: "Reading, courses and new skills."
        case .people: "Time with the people who matter."
        case .creativity: "Making, writing and music."
        case .outdoors: "Fresh air, nature and trips."
        case .home: "A tidy home, cooking and routines."
        }
    }

    public var symbol: String {
        switch self {
        case .fitness: "figure.run"
        case .productivity: "checkmark.circle"
        case .calm: "leaf"
        case .learning: "graduationcap"
        case .people: "person.2"
        case .creativity: "paintpalette"
        case .outdoors: "tree"
        case .home: "house"
        }
    }

    /// The kinds of ideas that come first.
    public var categories: Set<ActivityIdea.Category> {
        switch self {
        case .fitness: [.movement]
        case .productivity: [.planning, .learning]
        case .calm: [.mind, .rest]
        case .learning: [.learning, .mind]
        case .people: [.social]
        case .creativity: [.creative]
        case .outdoors: [.outdoors, .movement]
        case .home: [.home, .planning]
        }
    }

    /// The Home cards that matter most, in order.
    public var homeSections: [DashboardSection] {
        switch self {
        case .fitness: [.habits, .sleep, .dailyProgress]
        case .productivity: [.tasks, .focus, .agenda, .replies]
        case .calm: [.journalPrompt, .sleep, .screenTime]
        case .learning: [.goals, .focus, .dayIdeas]
        case .people: [.agenda, .replies, .dayIdeas]
        case .creativity: [.dayIdeas, .journalPrompt, .myModules]
        case .outdoors: [.weather, .dayIdeas, .habits]
        case .home: [.tasks, .habits, .quickActions]
        }
    }

    /// How many the user may pick, so the choice still says something.
    public static let limit = 3
}

extension DashboardLayout {
    /// The first Home for someone with these focuses: the usual cards, with the ones that matter
    /// most for the focuses right below Today and Weather, and their extra cards added.
    public static func starting(with focuses: [LifeFocus]) -> DashboardLayout {
        var featured: [DashboardSection] = []
        for focus in focuses {
            for section in focus.homeSections where !featured.contains(section) { featured.append(section) }
        }
        let base = DashboardLayout.default
        guard !featured.isEmpty else { return base }
        let top: [DashboardSection] = [.todayOverview, .weather]
        var order = base.order.filter { !featured.contains($0) || top.contains($0) }
        let insertAt = order.lastIndex { top.contains($0) }.map { $0 + 1 } ?? 0
        order.insert(contentsOf: featured.filter { !top.contains($0) }, at: insertAt)
        return DashboardLayout(order: order, hidden: base.hidden.subtracting(featured))
    }
}

extension PlanningProfile {
    /// The idea kinds the user's focuses favour.
    public var focusCategories: Set<ActivityIdea.Category> {
        focuses.reduce(into: Set<ActivityIdea.Category>()) { $0.formUnion($1.categories) }
    }

    /// The first focus an idea fits, for "Fits your focus: Fitness".
    public func focus(for idea: ActivityIdea) -> LifeFocus? {
        focuses.first { $0.categories.contains(idea.category) }
    }

    /// Picks or drops a focus; at most `LifeFocus.limit`, in the order they were picked.
    public mutating func toggleFocus(_ focus: LifeFocus) {
        if let index = focuses.firstIndex(of: focus) {
            focuses.remove(at: index)
        } else if focuses.count < LifeFocus.limit {
            focuses.append(focus)
        }
    }
}
