import Foundation

/// Something that occupies time on a day: an appointment, a time block, a scheduled task.
public struct SchedulableItem: Identifiable, Hashable, Sendable, Codable {
    public enum Source: String, Codable, Sendable { case standardEvent, externalEvent, timeBlock, task }

    public var id: String
    public var title: String
    public var interval: DateInterval
    public var source: Source
    /// Fixed items (appointments) are never moved by the planner.
    public var isFixed: Bool

    public init(id: String, title: String, interval: DateInterval, source: Source, isFixed: Bool) {
        self.id = id
        self.title = title
        self.interval = interval
        self.source = source
        self.isFixed = isFixed
    }
}

public enum IntervalMath {
    /// Merges overlapping or touching intervals.
    public static func merge(_ intervals: [DateInterval]) -> [DateInterval] {
        let sorted = intervals.filter { $0.duration > 0 }.sorted { $0.start < $1.start }
        var result: [DateInterval] = []
        for interval in sorted {
            if let last = result.last, interval.start <= last.end {
                result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                result.append(interval)
            }
        }
        return result
    }

    /// Total duration of the union of the intervals.
    public static func totalDuration(_ intervals: [DateInterval]) -> TimeInterval {
        merge(intervals).reduce(0) { $0 + $1.duration }
    }

    public static func clamp(_ interval: DateInterval, to window: DateInterval) -> DateInterval? {
        let start = max(interval.start, window.start)
        let end = min(interval.end, window.end)
        return end > start ? DateInterval(start: start, end: end) : nil
    }
}

public enum FreeSlotFinder {
    /// Free intervals inside `window` that are not covered by `busy` and are at least
    /// `minimumDuration` long.
    public static func freeSlots(in window: DateInterval, busy: [DateInterval], minimumDuration: TimeInterval = 0) -> [DateInterval] {
        let clipped = busy.compactMap { IntervalMath.clamp($0, to: window) }
        var cursor = window.start
        var slots: [DateInterval] = []
        for interval in IntervalMath.merge(clipped) {
            if interval.start > cursor {
                slots.append(DateInterval(start: cursor, end: interval.start))
            }
            cursor = max(cursor, interval.end)
        }
        if cursor < window.end {
            slots.append(DateInterval(start: cursor, end: window.end))
        }
        return slots.filter { $0.duration >= max(minimumDuration, 1) }
    }
}

public struct ScheduleConflict: Hashable, Sendable {
    public var first: SchedulableItem
    public var second: SchedulableItem
    public var overlap: DateInterval
}

public enum ConflictDetector {
    /// All pairs of items whose intervals overlap (touching end/start is not a conflict).
    public static func conflicts(in items: [SchedulableItem]) -> [ScheduleConflict] {
        let sorted = items.sorted { $0.interval.start < $1.interval.start }
        var result: [ScheduleConflict] = []
        var active: [SchedulableItem] = []
        for item in sorted {
            active.removeAll { $0.interval.end <= item.interval.start }
            for other in active {
                let start = max(other.interval.start, item.interval.start)
                let end = min(other.interval.end, item.interval.end)
                if end > start {
                    result.append(ScheduleConflict(first: other, second: item, overlap: DateInterval(start: start, end: end)))
                }
            }
            active.append(item)
        }
        return result
    }

    /// Items that would conflict with `candidate`.
    public static func conflicts(of candidate: DateInterval, with items: [SchedulableItem]) -> [SchedulableItem] {
        items.filter { $0.interval.start < candidate.end && candidate.start < $0.interval.end }
    }
}

// MARK: - Day load

public struct DayLoad: Equatable, Sendable, Codable {
    public enum Level: String, Codable, Sendable { case light, balanced, full, overloaded }

    public var windowMinutes: Int
    public var busyMinutes: Int
    public var freeMinutes: Int
    public var plannedTaskMinutes: Int
    public var level: Level

    /// Planned task minutes relative to free minutes (∞ when there is no free time).
    public var loadRatio: Double {
        freeMinutes == 0 ? (plannedTaskMinutes > 0 ? .infinity : 0) : Double(plannedTaskMinutes) / Double(freeMinutes)
    }
}

public enum DayLoadAnalyzer {
    public static func analyze(window: DateInterval, fixed: [DateInterval], taskMinutes: Int) -> DayLoad {
        let busy = Int(IntervalMath.totalDuration(fixed.compactMap { IntervalMath.clamp($0, to: window) }) / 60)
        let windowMinutes = Int(window.duration / 60)
        let free = max(0, windowMinutes - busy)
        let ratio = free == 0 ? (taskMinutes > 0 ? Double.infinity : 0) : Double(taskMinutes) / Double(free)
        let level: DayLoad.Level
        switch ratio {
        case ..<0.5: level = .light
        case ..<0.85: level = .balanced
        case ...1.0: level = .full
        default: level = .overloaded
        }
        return DayLoad(windowMinutes: windowMinutes, busyMinutes: busy, freeMinutes: free, plannedTaskMinutes: taskMinutes, level: level)
    }
}
