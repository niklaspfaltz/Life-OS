import Foundation

/// One day as the day planner shows it: what is on, the free time and, for the first days,
/// what could fill it. The same outlook feeds the planner screen and what Claude reads.
public struct DayOutlook: Hashable, Sendable, Identifiable {
    public var availability: DayAvailability
    /// nil for days the planner does not suggest anything for yet.
    public var suggestions: [DaySuggestion]?

    public var id: Date { availability.day }

    public init(availability: DayAvailability, suggestions: [DaySuggestion]?) {
        self.availability = availability
        self.suggestions = suggestions
    }
}

/// What the planner works with. Leave out what may not be used, e.g. tasks when Claude has
/// no access to them: nothing is suggested from it then.
public struct DayOutlookInput: Sendable {
    /// Calendar entries of the days (STANDARD occurrences and Apple Calendar events).
    public var events: [AgendaEvent]
    /// Blocks of the daily plans of the days: they take time, and what they plan is not suggested again.
    public var plannedBlocks: [PlannedBlock]
    public var tasks: [TaskSnapshot]
    public var habits: [HabitSnapshot]
    public var goals: [GoalSnapshot]
    public var profile: PlanningProfile
    /// The forecast, when there is one: outdoor ideas stay out of the rain.
    public var weather: IdeaWeather?
    /// Mail waiting for a reply now: a suggestion for the first day only. Left out of
    /// everything shared with Claude.
    public var mail: MailReplies?

    public init(events: [AgendaEvent] = [], plannedBlocks: [PlannedBlock] = [], tasks: [TaskSnapshot] = [],
                habits: [HabitSnapshot] = [], goals: [GoalSnapshot] = [], profile: PlanningProfile = PlanningProfile(),
                weather: IdeaWeather? = nil, mail: MailReplies? = nil) {
        self.events = events
        self.plannedBlocks = plannedBlocks
        self.tasks = tasks
        self.habits = habits
        self.goals = goals
        self.profile = profile
        self.weather = weather
        self.mail = mail
    }
}

public enum DayOutlookBuilder {
    /// - Parameters:
    ///   - start: the first day (usually today).
    ///   - suggestionDays: how many of the days get suggestions.
    ///   - now: free time of today starts here; days before it have none.
    public static func build(from start: Date, days: Int, input: DayOutlookInput, suggestionDays: Int, now: Date,
                             calendar: Calendar) -> [DayOutlook] {
        let first = calendar.startOfDay(for: start)
        let plannedTaskIDs = Set(input.plannedBlocks.compactMap(\.taskID))
        var result: [DayOutlook] = []
        for offset in 0..<max(days, 0) {
            let day = DayMath.addDays(offset, to: first, calendar: calendar)
            let interval = DayMath.dayInterval(containing: day, calendar: calendar)
            var busy: [DateInterval] = []
            var plannedTitles = Set<String>()
            for block in input.plannedBlocks where block.interval.start < interval.end && block.interval.end > interval.start {
                busy.append(block.interval)
                plannedTitles.insert(EventClassifier.fold(block.title))
            }
            // What is in the calendar that day is planned too ("Add to calendar" on a suggestion).
            for event in input.events where event.start < interval.end && event.end > interval.start {
                plannedTitles.insert(EventClassifier.fold(event.title))
            }
            let availability = AvailabilityCalculator.day(day, events: input.events, extraBusy: busy, rules: input.profile.rules,
                                                          activeHours: input.profile.activeHours, now: now, calendar: calendar)
            let suggestions: [DaySuggestion]? = offset < suggestionDays
                ? DaySuggestionEngine.suggest(for: availability, tasks: input.tasks, habits: input.habits, goals: input.goals,
                                              plannedTaskIDs: plannedTaskIDs, plannedTitles: plannedTitles, profile: input.profile,
                                              weather: input.weather, mail: offset == 0 ? input.mail : nil, calendar: calendar)
                : nil
            result.append(DayOutlook(availability: availability, suggestions: suggestions))
        }
        return result
    }

    /// A suggestion as a block of the day's plan ("Plan" in the day planner).
    public static func block(for suggestion: DaySuggestion) -> PlannedBlock {
        let kind: TimeBlockKind = switch suggestion.kind {
        case .task, .mail: .task
        case .goal: .focus
        case .habit, .activity: .personal
        }
        return PlannedBlock(title: suggestion.title, interval: suggestion.interval, kind: kind,
                            taskID: suggestion.kind == .task ? UUID(uuidString: suggestion.refID) : nil)
    }
}
