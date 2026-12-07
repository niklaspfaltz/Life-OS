import Foundation

/// The part of the day the planner may fill, e.g. 07:00–22:00.
public struct ActiveHours: Codable, Hashable, Sendable {
    public var startMinutes: Int
    public var endMinutes: Int

    public static let standard = ActiveHours(startMinutes: 7 * 60, endMinutes: 22 * 60)

    /// Clamped to a day, at least one hour long.
    public init(startMinutes: Int, endMinutes: Int) {
        let start = min(max(0, startMinutes), 23 * 60)
        self.startMinutes = start
        self.endMinutes = min(max(endMinutes, start + 60), 24 * 60)
    }

    private enum CodingKeys: String, CodingKey { case startMinutes, endMinutes }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(startMinutes: try c.decode(Int.self, forKey: .startMinutes), endMinutes: try c.decode(Int.self, forKey: .endMinutes))
    }

    public func window(on day: Date, calendar: Calendar) -> DateInterval {
        DateInterval(start: DayMath.date(on: day, minutesSinceMidnight: startMinutes, calendar: calendar),
                     end: DayMath.date(on: day, minutesSinceMidnight: endMinutes, calendar: calendar))
    }

    public static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}

/// One calendar entry as the day planner sees it.
public struct AvailabilityEntry: Identifiable, Hashable, Sendable {
    public enum Ignored: String, Codable, Sendable {
        /// A recurring work or school entry on a public holiday or during time off.
        case freeDay
    }

    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var calendarName: String?
    public var isRecurring: Bool
    public var category: TimeCategory
    public var source: ClassificationSource
    public var ruleID: UUID?
    public var ignored: Ignored?

    /// Whether the entry takes time on its day.
    public var blocksTime: Bool { ignored == nil && category.blocksTime }
}

/// What a day looks like: what is on, what kind of day it is and when there is free time.
public struct DayAvailability: Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case holiday, vacation, weekend, workday, schoolday, open

        public var title: String {
            switch self {
            case .holiday: "Public holiday"
            case .vacation: "Time off"
            case .weekend: "Weekend"
            case .workday: "Workday"
            case .schoolday: "School day"
            case .open: "Open day"
            }
        }

        public var symbol: String {
            switch self {
            case .holiday: "flag"
            case .vacation: "sun.max"
            case .weekend: "sun.haze"
            case .workday: "briefcase"
            case .schoolday: "graduationcap"
            case .open: "calendar"
            }
        }

        /// No work or school: room for longer plans such as a day trip.
        public var isFree: Bool { self == .holiday || self == .vacation || self == .weekend }
    }

    public var day: Date
    public var kind: Kind
    /// The entry that makes the day free, e.g. "Sommerferien".
    public var freeBecause: String?
    public var entries: [AvailabilityEntry]
    public var window: DateInterval
    /// Blocked time inside the active hours, merged.
    public var busy: [DateInterval]
    /// Free time inside the active hours (from now on, for today), each at least 15 minutes.
    public var free: [DateInterval]

    public var freeMinutes: Int { Int(free.reduce(0) { $0 + $1.duration } / 60) }
    public var isFreeDay: Bool { kind.isFree }
    public var longestFreeMinutes: Int { Int((free.map(\.duration).max() ?? 0) / 60) }
}

public enum AvailabilityCalculator {
    public static let minimumSlotMinutes = 15

    /// - Parameters:
    ///   - events: entries of any days; only those on `day` are used.
    ///   - extraBusy: time already planned, e.g. blocks of the daily plan.
    ///   - now: free time starts here (rounded up to five minutes) when it falls on `day`.
    public static func day(_ day: Date, events: [AgendaEvent], extraBusy: [DateInterval] = [], rules: [AvailabilityRule],
                           activeHours: ActiveHours = .standard, now: Date? = nil, calendar: Calendar) -> DayAvailability {
        let dayInterval = DayMath.dayInterval(containing: day, calendar: calendar)
        let onDay = events.filter { event in
            event.start < dayInterval.end
                && (event.end > dayInterval.start || (event.end == event.start && event.start >= dayInterval.start))
        }
        var entries = onDay.map { event -> AvailabilityEntry in
            let result = EventClassifier.classify(event, rules: rules)
            return AvailabilityEntry(id: event.id, title: event.title, start: event.start, end: event.end, isAllDay: event.isAllDay,
                                     calendarName: event.calendarName, isRecurring: event.isRecurring, category: result.category,
                                     source: result.source, ruleID: result.ruleID, ignored: nil)
        }

        // Holidays and time off: recurring work and school entries keep running in calendars, but do not happen.
        let freeEntry = entries
            .filter { $0.category.freesTheDay }
            .sorted { ($0.category == .holiday ? 0 : 1, $0.start) < ($1.category == .holiday ? 0 : 1, $1.start) }
            .first
        if freeEntry != nil {
            for index in entries.indices where entries[index].category.isObligation && entries[index].isRecurring {
                entries[index].ignored = .freeDay
            }
        }
        entries.sort { a, b in
            if a.isAllDay != b.isAllDay { return a.isAllDay }
            if a.start != b.start { return a.start < b.start }
            return a.title < b.title
        }

        let kind: DayAvailability.Kind
        if freeEntry?.category == .holiday {
            kind = .holiday
        } else if freeEntry != nil {
            kind = .vacation
        } else if entries.contains(where: { $0.blocksTime && $0.category == .work }) {
            kind = .workday
        } else if entries.contains(where: { $0.blocksTime && $0.category == .school }) {
            kind = .schoolday
        } else if calendar.isDateInWeekend(dayInterval.start) {
            kind = .weekend
        } else {
            kind = .open
        }

        let window = activeHours.window(on: dayInterval.start, calendar: calendar)
        var blocked: [DateInterval] = entries.filter(\.blocksTime).compactMap { entry in
            entry.isAllDay ? window : IntervalMath.clamp(DateInterval(start: entry.start, end: entry.end), to: window)
        }
        blocked += extraBusy.compactMap { IntervalMath.clamp($0, to: window) }
        let busy = IntervalMath.merge(blocked)

        var searchWindow = window
        if let now, now > window.start {
            let start = DayPlanner.align(now, granularity: 5, calendar: calendar)
            searchWindow = start < window.end ? DateInterval(start: start, end: window.end) : DateInterval(start: window.end, end: window.end)
        }
        let free = FreeSlotFinder.freeSlots(in: searchWindow, busy: busy, minimumDuration: TimeInterval(minimumSlotMinutes * 60))

        return DayAvailability(day: dayInterval.start, kind: kind, freeBecause: freeEntry?.title, entries: entries,
                               window: window, busy: busy, free: free)
    }
}
