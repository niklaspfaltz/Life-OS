import Foundation
import SwiftData
import StandardCore

/// Data that does not live in SwiftData: Apple Calendar events, Apple Health values and the
/// look and layout from the preferences, read live and handed in here.
public struct ExternalData: Sendable {
    /// Apple Calendar occurrences; `id` must be `BridgePayloadBuilder.externalEventID(…)`.
    public var appleEvents: [AgendaEvent]
    public var healthDays: [HealthDaySummary]
    /// nil when Health is not connected (sleep is then omitted, never zero).
    public var sleepNights: [SleepNight]?
    /// The look and layout and Claude's changes to it; nil leaves the layout record out.
    public var appLayout: AppLayout?
    public var layoutHistory: AppLayoutHistory

    public init(appleEvents: [AgendaEvent] = [], healthDays: [HealthDaySummary] = [], sleepNights: [SleepNight]? = nil,
                appLayout: AppLayout? = nil, layoutHistory: AppLayoutHistory = AppLayoutHistory()) {
        self.appleEvents = appleEvents
        self.healthDays = healthDays
        self.sleepNights = sleepNights
        self.appLayout = appLayout
        self.layoutHistory = layoutHistory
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
            records += fetch(TaskItem.self).map { builder.task($0.snapshot, updatedAt: $0.updatedAt) }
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
            records += fetch(FocusSession.self).filter { $0.startedAt >= cutoff }.map { builder.focusSession($0.snapshot) }
        }
        if modules.contains(.custom) {
            let cutoff = DayMath.addDays(-Self.customEntryDaysBack, to: calendar.startOfDay(for: now), calendar: calendar)
            for module in fetch(CustomModule.self) {
                records.append(builder.customModule(id: module.id, module.definition, createdAt: module.createdAt, updatedAt: module.updatedAt))
                records += (module.entries ?? []).filter { $0.date >= cutoff }.map { builder.customEntry($0.snapshot(moduleID: module.id)) }
            }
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

    /// Everything `InsightsCalculator` needs, from the store.
    public func insightsInput(sleepNights: [SleepNight]?) -> InsightsInput {
        InsightsInput(tasks: fetch(TaskItem.self).map(\.snapshot),
                      habits: fetch(Habit.self).map(\.snapshot),
                      focusSessions: fetch(FocusSession.self).map(\.snapshot),
                      sleepNights: sleepNights,
                      goals: fetch(Goal.self).filter { !$0.isArchived }.map(\.snapshot),
                      journalDays: fetch(JournalEntry.self).map(\.day))
    }

    public func eventWindow(now: Date) -> DateInterval {
        let today = calendar.startOfDay(for: now)
        return DateInterval(start: DayMath.addDays(-Self.eventWindowDaysBack, to: today, calendar: calendar),
                            end: DayMath.addDays(Self.eventWindowDaysAhead, to: today, calendar: calendar))
    }

    private func fetch<T: PersistentModel>(_ type: T.Type) -> [T] {
        (try? context.fetch(FetchDescriptor<T>())) ?? []
    }
}
