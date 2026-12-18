import Foundation
import SwiftData
import StandardCore

/// Data that does not live in SwiftData: Apple Calendar events, Apple Health values, the
/// look and layout and the planning profile from the preferences, read live and handed in here.
public struct ExternalData: Sendable {
    /// Apple Calendar occurrences; `id` must be `BridgePayloadBuilder.externalEventID(…)`.
    /// They must cover the next two weeks for the day planner.
    public var appleEvents: [AgendaEvent]
    public var healthDays: [HealthDaySummary]
    /// nil when Health is not connected (sleep is then omitted, never zero).
    public var sleepNights: [SleepNight]?
    /// The look and layout and Claude's changes to it; nil leaves the layout record out.
    public var appLayout: AppLayout?
    public var layoutHistory: AppLayoutHistory
    /// The day-planning preferences; nil leaves the day planner's records out.
    public var planning: PlanningProfile?
    /// Which free-time activities count as productive; nil leaves the ratings record out.
    public var freeTime: FreeTimeProfile?
    /// What Claude may see of mail; nil leaves mail out.
    public var mail: MailShare?

    public init(appleEvents: [AgendaEvent] = [], healthDays: [HealthDaySummary] = [], sleepNights: [SleepNight]? = nil,
                appLayout: AppLayout? = nil, layoutHistory: AppLayoutHistory = AppLayoutHistory(), planning: PlanningProfile? = nil,
                freeTime: FreeTimeProfile? = nil, mail: MailShare? = nil) {
        self.appleEvents = appleEvents
        self.healthDays = healthDays
        self.sleepNights = sleepNights
        self.appLayout = appLayout
        self.layoutHistory = layoutHistory
        self.planning = planning
        self.freeTime = freeTime
        self.mail = mail
    }

    public static let none = ExternalData()
}

/// Turns the store into Claude-readable records (`BridgeRecord`). The same records feed the
/// device's reads (`BridgeReader`) and the server mirror, so both see identical data.
@MainActor
public final class RecordExporter {
    private let context: ModelContext
    public var calendar: Calendar

    /// Window of event occurrences exported around today.
    public static let eventWindowDaysBack = 30
    public static let eventWindowDaysAhead = 120
    /// Entries of the user's own modules are exported for the last year.
    public static let customEntryDaysBack = 366

    public init(context: ModelContext, calendar: Calendar = .current) {
        self.context = context
        self.calendar = calendar
    }

    public func records(for modules: Set<AIModule>, external: ExternalData, includeHealth: Bool,
                        now: Date = Date()) -> [BridgeRecord] {
        let builder = BridgePayloadBuilder(calendar: calendar)
        var records: [BridgeRecord] = []

        if modules.contains(.tasks) {
            records += fetch(TaskItem.self).map { [windows = windowStarts] in builder.task($0.snapshot(windows: windows), updatedAt: $0.updatedAt) }
        }
        if modules.contains(.calendar) {
            let window = eventWindow(now: now)
            for event in fetch(StandardEvent.self) {
                for occurrence in event.occurrences(in: window, calendar: calendar) {
                    records.append(builder.event(occurrence, updatedAt: event.updatedAt))
                }
            }
            records += external.appleEvents.map { builder.event($0, updatedAt: now) }
        }
        if modules.contains(.planner) {
            records += fetch(DailyPlan.self).map {
                builder.dailyPlan(id: $0.id, day: $0.day, blocks: $0.plannedBlocks, notes: $0.notes, updatedAt: $0.updatedAt)
            }
            if let profile = external.planning {
                // Suggestions only draw on what Claude may read; titles of entries only with calendar access.
                let days = dayOutlook(from: now, days: BridgePayloadBuilder.dayContextDays, appleEvents: external.appleEvents,
                                      profile: profile, sources: modules, suggestionDays: BridgePayloadBuilder.suggestionDays, now: now)
                records += days.map {
                    builder.dayContext($0.availability, suggestions: $0.suggestions, includeTitles: modules.contains(.calendar),
                                       activeHours: profile.activeHours, updatedAt: now)
                }
                records.append(builder.planningProfile(profile, updatedAt: now))
            }
        }
        if modules.contains(.habits) {
            records += fetch(Habit.self).map { builder.habit($0.snapshot, category: $0.category, today: now, updatedAt: $0.updatedAt) }
        }
        if modules.contains(.journal) {
            records += fetch(JournalEntry.self).map { builder.journalEntry($0.snapshot, updatedAt: $0.updatedAt) }
        }
        if modules.contains(.collector) {
            records += fetch(CollectorItem.self).map { builder.collectionItem($0.snapshot, model: $0.model, updatedAt: $0.updatedAt) }
        }
        if modules.contains(.knowledge) {
            records += fetch(KnowledgeNote.self).map { builder.note($0.snapshot, source: $0.source) }
        }
        if modules.contains(.goals) {
            records += fetch(Goal.self).map { goal in
                builder.goal(goal.snapshot, details: goal.details,
                             milestones: goal.sortedMilestones.map { .init(id: $0.id, title: $0.title, isCompleted: $0.isCompleted) },
                             now: now, updatedAt: goal.updatedAt)
            }
        }
        if modules.contains(.focus) {
            let cutoff = DayMath.addDays(-365, to: now, calendar: calendar)
            records += fetch(FocusSession.self).filter { $0.startedAt >= cutoff }.map { builder.focusSession($0.snapshot, taskID: modules.contains(.tasks) ? $0.taskID : nil) }
        }
        if modules.contains(.custom) {
            let cutoff = DayMath.addDays(-Self.customEntryDaysBack, to: calendar.startOfDay(for: now), calendar: calendar)
            for module in fetch(CustomModule.self) {
                records.append(builder.customModule(id: module.id, module.definition, createdAt: module.createdAt, updatedAt: module.updatedAt))
                records += (module.entries ?? []).filter { $0.date >= cutoff }.map { builder.customEntry($0.snapshot(moduleID: module.id)) }
            }
        }
        if modules.contains(.freeTime) {
            // Twelve weeks: enough for a weekly review and the weeks before it.
            let cutoff = DayMath.addDays(-FreeTimeLog.sharedDays, to: calendar.startOfDay(for: now), calendar: calendar)
            records += fetch(FreeTimeEntry.self).filter { $0.day >= cutoff }.map { builder.freeTimeEntry($0.snapshot) }
            if let profile = external.freeTime {
                records.append(builder.freeTimeProfile(profile, updatedAt: now))
            }
            if let planning = external.planning {
                // How the last week's days split, so Claude logs only free time. Focus labels only
                // with Focus access; the day's screen time stays on the device.
                let today = calendar.startOfDay(for: now)
                for back in (0...FreeTimeLogDraft.daysBack).reversed() {
                    let overview = freeTimeOverview(day: DayMath.addDays(-back, to: today, calendar: calendar),
                                                    appleEvents: external.appleEvents, profile: planning)
                    records.append(builder.freeTimeDay(overview, includeFocusLabels: modules.contains(.focus), updatedAt: now))
                }
            }
        }
        if modules.contains(.mail), let mail = external.mail {
            // Sender, subject and time of mail that waits, the mailboxes and Claude's drafts; never message text.
            records += builder.mailRecords(mail)
        }
        if modules.contains(.health), includeHealth {
            let nightsByDay = Dictionary((external.sleepNights ?? []).map { (DayMath.dayKey($0.day, calendar: calendar), $0) },
                                         uniquingKeysWith: { first, _ in first })
            records += external.healthDays.map {
                builder.healthDay($0, sleep: nightsByDay[DayMath.dayKey($0.day, calendar: calendar)], updatedAt: now)
            }
        }
        if modules.contains(.appearance), let layout = external.appLayout {
            records.append(builder.appLayout(layout, history: external.layoutHistory, updatedAt: now))
        }
        if modules.contains(.insights) {
            let input = insightsInput(sleepNights: includeHealth ? external.sleepNights : nil)
            for weeksBack in 0..<8 {
                let day = DayMath.addDays(-7 * weeksBack, to: now, calendar: calendar)
                let summary = InsightsCalculator.weekly(containing: day, input: input, calendar: calendar, now: now)
                records.append(builder.periodSummary(summary, period: .week, includeHealth: includeHealth, updatedAt: now))
            }
            for monthsBack in 0..<6 {
                guard let day = calendar.date(byAdding: .month, value: -monthsBack, to: now) else { continue }
                let summary = InsightsCalculator.monthly(containing: day, input: input, calendar: calendar, now: now)
                records.append(builder.periodSummary(summary, period: .month, includeHealth: includeHealth, updatedAt: now))
            }
        }
        return records
    }

    /// The day planner's view of `days` days from `start`: entries, free time and suggestions.
    /// - Parameters:
    ///   - appleEvents: Apple Calendar events covering the days.
    ///   - sources: suggestions use tasks, habits and goals only when their module is in here.
    public func dayOutlook(from start: Date, days: Int, appleEvents: [AgendaEvent], profile: PlanningProfile,
                           sources: Set<AIModule> = Set(AIModule.allCases), suggestionDays: Int, weather: IdeaWeather? = nil,
                           mail: MailReplies? = nil, now: Date = Date()) -> [DayOutlook] {
        let first = calendar.startOfDay(for: start)
        let window = DateInterval(start: first, end: DayMath.addDays(max(days, 1), to: first, calendar: calendar))
        var events: [AgendaEvent] = []
        for event in fetch(StandardEvent.self) { events += event.occurrences(in: window, calendar: calendar) }
        events += appleEvents.filter { $0.start < window.end && $0.end >= window.start }
        let windowStart = window.start, windowEnd = window.end
        let plans = (try? context.fetch(FetchDescriptor<DailyPlan>(predicate: #Predicate { $0.day >= windowStart && $0.day < windowEnd }))) ?? []
        let input = DayOutlookInput(
            events: events,
            plannedBlocks: plans.flatMap(\.plannedBlocks),
            tasks: sources.contains(.tasks) ? fetch(TaskItem.self).filter { !$0.isCompleted }.map { [windows = windowStarts] in $0.snapshot(windows: windows) } : [],
            habits: sources.contains(.habits) ? fetch(Habit.self).filter { !$0.isArchived }.map(\.snapshot) : [],
            goals: sources.contains(.goals) ? fetch(Goal.self).filter { !$0.isArchived }.map(\.snapshot) : [],
            profile: profile,
            weather: weather,
            mail: mail)
        return DayOutlookBuilder.build(from: first, days: days, input: input, suggestionDays: suggestionDays, now: now, calendar: calendar)
    }

    /// The evening reflection for a day: its plan, due habits, free time and quick picks.
    public func eveningReview(day: Date, appleEvents: [AgendaEvent], profile: PlanningProfile) -> EveningReview {
        let first = calendar.startOfDay(for: day)
        let window = DateInterval(start: first, end: DayMath.addDays(1, to: first, calendar: calendar))
        var events: [AgendaEvent] = []
        for event in fetch(StandardEvent.self) { events += event.occurrences(in: window, calendar: calendar) }
        events += appleEvents.filter { $0.start < window.end && $0.end >= window.start }
        let windowStart = window.start, windowEnd = window.end
        let plans = (try? context.fetch(FetchDescriptor<DailyPlan>(predicate: #Predicate { $0.day >= windowStart && $0.day < windowEnd }))) ?? []
        let blocks = plans.flatMap(\.plannedBlocks)
        let taskIDs = Set(blocks.compactMap(\.taskID))
        return EveningReview.build(day: day, events: events, plannedBlocks: blocks,
                                   tasks: fetch(TaskItem.self).filter { taskIDs.contains($0.id) }.map { [windows = windowStarts] in $0.snapshot(windows: windows) },
                                   habits: fetch(Habit.self).filter { !$0.isArchived }.map(\.snapshot),
                                   profile: profile, calendar: calendar)
    }

    /// Where a day's active hours went: calendar entries that concern the user and focus
    /// sessions count by themselves; what is left is the free time to log.
    /// - Parameters:
    ///   - appleEvents: Apple Calendar events covering the day.
    ///   - screenTimeMinutes: the day's screen time the user logged, shown on the device only.
    public func freeTimeOverview(day: Date, appleEvents: [AgendaEvent], profile: PlanningProfile,
                                 screenTimeMinutes: Int? = nil, sleep: [DateInterval] = [],
                                 travel: [DateInterval] = []) -> FreeTimeDayOverview {
        let window = DayMath.dayInterval(containing: day, calendar: calendar)
        var events: [AgendaEvent] = []
        for event in fetch(StandardEvent.self) { events += event.occurrences(in: window, calendar: calendar) }
        events += appleEvents.filter { $0.start < window.end && $0.end > window.start }
        return FreeTimeDayOverview.build(
            day: window.start, events: CalendarGrid.deduplicate(events), rules: profile.rules, activeHours: profile.activeHours,
            focusSessions: fetch(FocusSession.self).filter { $0.startedAt < window.end && $0.endedAt > window.start }.map(\.snapshot),
            logged: fetch(FreeTimeEntry.self).filter { $0.day >= window.start && $0.day < window.end }.map(\.snapshot),
            screenTimeMinutes: screenTimeMinutes, calendar: calendar, sleep: sleep, travel: travel)
    }

    /// The days whose split Claude sees (today and the six days before), as Apple Calendar
    /// events must cover them.
    public func freeTimeWindow(now: Date) -> DateInterval {
        let today = calendar.startOfDay(for: now)
        return DateInterval(start: DayMath.addDays(-FreeTimeLogDraft.daysBack, to: today, calendar: calendar),
                            end: DayMath.addDays(1, to: today, calendar: calendar))
    }

    /// Everything `InsightsCalculator` needs, from the store.
    public func insightsInput(sleepNights: [SleepNight]?) -> InsightsInput {
        InsightsInput(tasks: fetch(TaskItem.self).map { [windows = windowStarts] in $0.snapshot(windows: windows) },
                      habits: fetch(Habit.self).map(\.snapshot),
                      focusSessions: fetch(FocusSession.self).map(\.snapshot),
                      sleepNights: sleepNights,
                      goals: fetch(Goal.self).filter { !$0.isArchived }.map(\.snapshot),
                      journalDays: fetch(JournalEntry.self).map(\.day))
    }

    /// The days the day planner shares with Claude (today and the next 13 days).
    public func plannerWindow(now: Date) -> DateInterval {
        let today = calendar.startOfDay(for: now)
        return DateInterval(start: today, end: DayMath.addDays(BridgePayloadBuilder.dayContextDays, to: today, calendar: calendar))
    }

    public func eventWindow(now: Date) -> DateInterval {
        let today = calendar.startOfDay(for: now)
        return DateInterval(start: DayMath.addDays(-Self.eventWindowDaysBack, to: today, calendar: calendar),
                            end: DayMath.addDays(Self.eventWindowDaysAhead, to: today, calendar: calendar))
    }

    /// Task id → start of its time frame (`TaskWindow`).
    private var windowStarts: [UUID: Date] {
        Dictionary(fetch(TaskWindow.self).map { ($0.taskID, $0.notBefore) }, uniquingKeysWith: { first, _ in first })
    }

    private func fetch<T: PersistentModel>(_ type: T.Type) -> [T] {
        (try? context.fetch(FetchDescriptor<T>())) ?? []
    }
}
