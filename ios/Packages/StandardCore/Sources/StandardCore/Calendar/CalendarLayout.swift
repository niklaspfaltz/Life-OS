import Foundation

/// Unified representation of an appointment from STANDARD or an external (Apple) calendar.
public struct AgendaEvent: Identifiable, Hashable, Sendable, Codable {
    public enum Source: String, Codable, Sendable { case standard, apple }

    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    public var notes: String?
    public var calendarName: String?
    public var colorHex: String?
    public var source: Source
    /// External events from read-only calendars cannot be edited.
    public var isEditable: Bool
    public var isRecurring: Bool
    /// The calendar shows the entry as "free" (EventKit availability). nil when unknown.
    public var showsAsFree: Bool?
    /// The same for every occurrence of a repeating entry (nil for single entries), so the
    /// user can say a whole series does not concern them.
    public var seriesID: String?

    public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool = false, location: String? = nil,
                notes: String? = nil, calendarName: String? = nil, colorHex: String? = nil, source: Source,
                isEditable: Bool = true, isRecurring: Bool = false, showsAsFree: Bool? = nil, seriesID: String? = nil) {
        self.id = id
        self.title = title
        self.start = start
        self.end = max(end, start)
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.calendarName = calendarName
        self.colorHex = colorHex
        self.source = source
        self.isEditable = isEditable
        self.isRecurring = isRecurring
        self.showsAsFree = showsAsFree
        self.seriesID = seriesID
    }

    public var interval: DateInterval { DateInterval(start: start, end: end) }
}

/// Places overlapping timed events side by side for the day/week timeline.
public enum EventColumnLayout {
    public struct Placement: Hashable, Sendable {
        public var eventID: String
        public var column: Int
        public var columnCount: Int
    }

    /// Classic cluster layout: events that (transitively) overlap form a cluster; each event
    /// gets the first free column; all events of a cluster share the cluster's column count.
    public static func layout(_ events: [AgendaEvent]) -> [String: Placement] {
        let sorted = events.filter { !$0.isAllDay }.sorted {
            $0.start != $1.start ? $0.start < $1.start : $0.end > $1.end
        }
        var placements: [String: Placement] = [:]
        var cluster: [(event: AgendaEvent, column: Int)] = []
        var columnEnds: [Date] = []
        var clusterEnd = Date.distantPast

        func flush() {
            let count = max(1, columnEnds.count)
            for entry in cluster {
                placements[entry.event.id] = Placement(eventID: entry.event.id, column: entry.column, columnCount: count)
            }
            cluster.removeAll()
            columnEnds.removeAll()
        }

        for event in sorted {
            if event.start >= clusterEnd && !cluster.isEmpty { flush() }
            let effectiveEnd = max(event.end, event.start.addingTimeInterval(15 * 60)) // minimum visual height
            if let free = columnEnds.firstIndex(where: { $0 <= event.start }) {
                columnEnds[free] = effectiveEnd
                cluster.append((event, free))
            } else {
                columnEnds.append(effectiveEnd)
                cluster.append((event, columnEnds.count - 1))
            }
            clusterEnd = max(clusterEnd, effectiveEnd)
        }
        flush()
        return placements
    }
}

public enum CalendarGrid {
    /// Days to show in a month grid: complete weeks covering the month, starting at
    /// `calendar.firstWeekday`. Always a multiple of 7 (5 or 6 weeks).
    public static func monthGridDays(for month: Date, calendar: Calendar) -> [Date] {
        let monthInterval = DayMath.monthInterval(containing: month, calendar: calendar)
        let firstWeek = DayMath.weekInterval(containing: monthInterval.start, calendar: calendar).start
        let lastDay = monthInterval.end.addingTimeInterval(-1)
        let lastWeek = DayMath.weekInterval(containing: lastDay, calendar: calendar)
        return DayMath.days(in: DateInterval(start: firstWeek, end: lastWeek.end), calendar: calendar)
    }

    /// The 7 days of the week containing `date`.
    public static func weekDays(containing date: Date, calendar: Calendar) -> [Date] {
        DayMath.days(in: DayMath.weekInterval(containing: date, calendar: calendar), calendar: calendar)
    }

    /// Events grouped by the start of each day they touch (multi-day events appear on every day).
    public static func groupByDay(_ events: [AgendaEvent], in range: DateInterval, calendar: Calendar) -> [Date: [AgendaEvent]] {
        var result: [Date: [AgendaEvent]] = [:]
        for day in DayMath.days(in: range, calendar: calendar) {
            let dayInterval = DayMath.dayInterval(containing: day, calendar: calendar)
            let hits = events.filter { event in
                if event.start == event.end { return dayInterval.contains(event.start) }
                return event.start < dayInterval.end && event.end > dayInterval.start
            }
            if !hits.isEmpty {
                result[day] = hits.sorted {
                    if $0.isAllDay != $1.isAllDay { return $0.isAllDay }
                    return $0.start < $1.start
                }
            }
        }
        return result
    }

    /// Removes duplicates of the same external event that can appear when an event is both
    /// linked in STANDARD and returned by EventKit (same `id`), keeping the first occurrence.
    public static func deduplicate(_ events: [AgendaEvent]) -> [AgendaEvent] {
        var seen = Set<String>()
        return events.filter { seen.insert($0.id).inserted }
    }
}
