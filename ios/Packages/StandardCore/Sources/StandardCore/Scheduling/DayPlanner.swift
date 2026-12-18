import Foundation

/// A task the planner may place into free time.
public struct PlannableTask: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var title: String
    public var estimatedMinutes: Int?
    public var priority: TaskPriority
    public var dueDate: Date?

    public init(id: UUID, title: String, estimatedMinutes: Int?, priority: TaskPriority, dueDate: Date?) {
        self.id = id
        self.title = title
        self.estimatedMinutes = estimatedMinutes
        self.priority = priority
        self.dueDate = dueDate
    }

    public init(_ task: TaskSnapshot) {
        self.init(id: task.id, title: task.title, estimatedMinutes: task.estimatedMinutes,
                  priority: task.priority, dueDate: task.dueDate)
    }
}

public enum TimeBlockKind: String, Codable, CaseIterable, Sendable {
    case task, focus, `break`, personal
}

/// A proposed or stored block of a daily plan.
public struct PlannedBlock: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var title: String
    public var interval: DateInterval
    public var kind: TimeBlockKind
    public var taskID: UUID?

    public init(id: UUID = UUID(), title: String, interval: DateInterval, kind: TimeBlockKind, taskID: UUID? = nil) {
        self.id = id
        self.title = title
        self.interval = interval
        self.kind = kind
        self.taskID = taskID
    }
}

public struct PlannerSettings: Hashable, Sendable, Codable {
    /// Minutes assumed for tasks without an estimate. Marked as an estimate in the UI.
    public var defaultEstimateMinutes: Int
    /// Break inserted after each task block (if time allows).
    public var breakMinutes: Int
    /// Tasks longer than this are split into several blocks.
    public var maxBlockMinutes: Int
    /// Blocks are aligned to this many minutes.
    public var granularityMinutes: Int

    public init(defaultEstimateMinutes: Int = 30, breakMinutes: Int = 10, maxBlockMinutes: Int = 90, granularityMinutes: Int = 5) {
        self.defaultEstimateMinutes = defaultEstimateMinutes
        self.breakMinutes = breakMinutes
        self.maxBlockMinutes = max(15, maxBlockMinutes)
        self.granularityMinutes = max(1, granularityMinutes)
    }
}

public struct DayPlanSuggestion: Sendable, Equatable {
    public var blocks: [PlannedBlock]
    public var unscheduled: [PlannableTask]
    /// IDs of tasks whose duration was assumed (no estimate recorded).
    public var estimatedTaskIDs: Set<UUID>
    public var load: DayLoad
}

/// Builds a realistic plan for one day: places open tasks into free time around fixed
/// appointments, highest urgency first, with breaks. Never moves fixed items.
public enum DayPlanner {
    public static func suggest(window: DateInterval, fixed: [SchedulableItem], tasks: [PlannableTask],
                               settings: PlannerSettings = PlannerSettings(), now: Date? = nil,
                               calendar: Calendar) -> DayPlanSuggestion {
        // Do not plan into the past.
        var effectiveWindow = window
        if let now, now > window.start {
            let aligned = align(now, granularity: settings.granularityMinutes, calendar: calendar)
            effectiveWindow = aligned < window.end ? DateInterval(start: aligned, end: window.end) : DateInterval(start: window.end, end: window.end)
        }

        var free = FreeSlotFinder.freeSlots(in: effectiveWindow, busy: fixed.map(\.interval),
                                            minimumDuration: TimeInterval(settings.granularityMinutes * 60))
        let ordered = prioritize(tasks, day: window.start, calendar: calendar)

        var blocks: [PlannedBlock] = []
        var unscheduled: [PlannableTask] = []
        var estimated = Set<UUID>()
        var totalTaskMinutes = 0

        for task in ordered {
            let minutes = task.estimatedMinutes ?? settings.defaultEstimateMinutes
            if task.estimatedMinutes == nil { estimated.insert(task.id) }
            totalTaskMinutes += minutes

            // Split long tasks into chunks of at most maxBlockMinutes.
            var chunks: [Int] = []
            var remaining = minutes
            while remaining > 0 {
                let chunk = min(remaining, settings.maxBlockMinutes)
                chunks.append(chunk)
                remaining -= chunk
            }

            var placed: [PlannedBlock] = []
            var trialFree = free
            var success = true
            for (index, chunk) in chunks.enumerated() {
                let needed = TimeInterval(chunk * 60)
                guard let slotIndex = trialFree.firstIndex(where: { $0.duration >= needed }) else {
                    success = false
                    break
                }
                let slot = trialFree[slotIndex]
                let interval = DateInterval(start: slot.start, duration: needed)
                let title = chunks.count > 1 ? "\(task.title) (\(index + 1)/\(chunks.count))" : task.title
                placed.append(PlannedBlock(title: title, interval: interval, kind: .task, taskID: task.id))

                // Consume the slot plus a break, if the break fits.
                var consumedEnd = interval.end
                let breakEnd = consumedEnd.addingTimeInterval(TimeInterval(settings.breakMinutes * 60))
                if settings.breakMinutes > 0, breakEnd <= slot.end {
                    placed.append(PlannedBlock(title: "Break", interval: DateInterval(start: consumedEnd, end: breakEnd), kind: .break))
                    consumedEnd = breakEnd
                }
                if consumedEnd < slot.end {
                    trialFree[slotIndex] = DateInterval(start: consumedEnd, end: slot.end)
                } else {
                    trialFree.remove(at: slotIndex)
                }
            }

            if success {
                blocks.append(contentsOf: placed)
                free = trialFree
            } else {
                unscheduled.append(task)
            }
        }

        // Drop a trailing break that is not followed by anything in the same free stretch.
        blocks = removeDanglingBreaks(blocks)
        blocks.sort { $0.interval.start < $1.interval.start }

        let load = DayLoadAnalyzer.analyze(window: window, fixed: fixed.map(\.interval), taskMinutes: totalTaskMinutes)
        return DayPlanSuggestion(blocks: blocks, unscheduled: unscheduled, estimatedTaskIDs: estimated, load: load)
    }

    /// Urgency order: overdue → due today → higher priority → due sooner → shorter first.
    public static func prioritize(_ tasks: [PlannableTask], day: Date, calendar: Calendar) -> [PlannableTask] {
        let dayStart = calendar.startOfDay(for: day)
        let dayEnd = DayMath.addDays(1, to: dayStart, calendar: calendar)
        func bucket(_ t: PlannableTask) -> Int {
            guard let due = t.dueDate else { return 3 }
            if due < dayStart { return 0 }
            if due < dayEnd { return 1 }
            return 2
        }
        return tasks.sorted { a, b in
            let ba = bucket(a), bb = bucket(b)
            if ba != bb { return ba < bb }
            if a.priority != b.priority { return a.priority > b.priority }
            if let ad = a.dueDate, let bd = b.dueDate, ad != bd { return ad < bd }
            let am = a.estimatedMinutes ?? Int.max, bm = b.estimatedMinutes ?? Int.max
            if am != bm { return am < bm }
            return a.title < b.title
        }
    }

    static func align(_ date: Date, granularity: Int, calendar: Calendar) -> Date {
        let minutes = DayMath.minutesSinceMidnight(date, calendar: calendar)
        let seconds = calendar.component(.second, from: date)
        let rounded = ((minutes + (seconds > 0 ? 1 : 0) + granularity - 1) / granularity) * granularity
        return DayMath.date(on: date, minutesSinceMidnight: rounded, calendar: calendar)
    }

    private static func removeDanglingBreaks(_ blocks: [PlannedBlock]) -> [PlannedBlock] {
        let sorted = blocks.sorted { $0.interval.start < $1.interval.start }
        var result: [PlannedBlock] = []
        for (index, block) in sorted.enumerated() {
            if block.kind == .break {
                let next = index + 1 < sorted.count ? sorted[index + 1] : nil
                guard let next, next.interval.start == block.interval.end else { continue }
            }
            result.append(block)
        }
        return result
    }
}

/// Moves unfinished tasks of a past day to a target day.
public enum Rescheduler {
    public struct Move: Hashable, Sendable {
        public var taskID: UUID
        public var newDueDate: Date
    }

    /// Open tasks that were due or scheduled on `day` get a new (all-day) due date on `targetDay`.
    /// Their time-block scheduling is cleared by the caller.
    public static func movesForUnfinished(tasks: [TaskSnapshot], from day: Date, to targetDay: Date, calendar: Calendar) -> [Move] {
        let target = calendar.startOfDay(for: targetDay)
        return tasks
            .filter { !$0.isCompleted && ($0.isDue(on: day, calendar: calendar) || $0.isScheduled(on: day, calendar: calendar)) }
            .map { Move(taskID: $0.id, newDueDate: target) }
    }
}
