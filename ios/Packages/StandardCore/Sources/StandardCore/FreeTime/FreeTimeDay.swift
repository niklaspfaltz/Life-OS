import Foundation

/// Where a day's active hours went, so the user logs only their free time. Calendar entries
/// that concern the user and focus sessions come from the app; what is left is free time.
/// Calendar time, focus time and free time add up to the active hours.
public struct FreeTimeDayOverview: Hashable, Sendable {
    /// Focus sessions under one label.
    public struct Focus: Hashable, Sendable, Identifiable {
        /// The session's label, else its category, else "Focus".
        public var label: String
        public var minutes: Int
        public var id: String { FreeTimeLog.key(label) }

        public init(label: String, minutes: Int) {
            self.label = label
            self.minutes = minutes
        }
    }

    public var day: Date
    /// The active hours of the day.
    public var activeMinutes: Int
    /// Calendar entries that concern the user, within the active hours.
    public var calendarMinutes: Int
    public var recordedSleepMinutes = 0
    public var sleepMinutes = 0
    public var travelMinutes = 0
    public var productiveMinutes: Int { activeMinutes - freeMinutes }
    /// Focus sessions outside those entries, longest first.
    public var focus: [Focus]
    /// The rest of the active hours: the time to log.
    public var freeMinutes: Int
    /// Free time logged for the day, by the user or by Claude.
    public var loggedMinutes: Int
    /// The day's total from Screen time, as the user logged it.
    public var screenTimeMinutes: Int?

    public var focusMinutes: Int { focus.reduce(0) { $0 + $1.minutes } }
    /// Free time nobody has said anything about yet.
    public var unloggedMinutes: Int { max(0, freeMinutes - loggedMinutes) }

    public static let unlabeledFocus = "Focus"

    public init(day: Date, activeMinutes: Int, calendarMinutes: Int, focus: [Focus], freeMinutes: Int, loggedMinutes: Int,
                screenTimeMinutes: Int?) {
        self.day = day
        self.activeMinutes = activeMinutes
        self.calendarMinutes = calendarMinutes
        self.focus = focus
        self.freeMinutes = freeMinutes
        self.loggedMinutes = loggedMinutes
        self.screenTimeMinutes = screenTimeMinutes
    }

    /// - Parameters:
    ///   - events: Life OS and Apple Calendar entries; entries the user said do not concern them
    ///     are left out by the caller, and `rules` say what the rest mean, as in the day planner.
    ///   - focusSessions: sessions of any day; only the parts inside this day's free time count,
    ///     and a session counts for at most the time it was focused.
    public static func build(day: Date, events: [AgendaEvent], rules: [AvailabilityRule], activeHours: ActiveHours,
                             focusSessions: [FocusSessionSnapshot], logged: [FreeTimeEntrySnapshot], screenTimeMinutes: Int?,
                             calendar: Calendar, sleep: [DateInterval] = [], travel: [DateInterval] = []) -> FreeTimeDayOverview {
        let availability = AvailabilityCalculator.day(day, events: events, rules: rules, activeHours: activeHours, now: nil,
                                                      calendar: calendar)
        let window = availability.window
        let busy = IntervalMath.merge(availability.busy.compactMap { $0.intersection(with: window) })
        var open = subtract(busy, from: [window])
        // Count each minute once. Calendar takes priority, then recorded sleep, travel and focus.
        func take(_ spans: [DateInterval]) -> Int {
            let before = open.reduce(0.0) { $0 + $1.duration }
            open = subtract(IntervalMath.merge(spans), from: open)
            return Int(((before - open.reduce(0.0) { $0 + $1.duration }) / 60).rounded())
        }
        let sleepMinutes = take(sleep)
        let travelMinutes = take(travel)

        var seconds: [String: (label: String, seconds: TimeInterval)] = [:]
        let sessions = focusSessions.sorted { $0.startedAt != $1.startedAt ? $0.startedAt < $1.startedAt : $0.id.uuidString < $1.id.uuidString }
        for session in sessions where session.endedAt > session.startedAt && session.focusedSeconds > 0 {
            let span = DateInterval(start: session.startedAt, end: session.endedAt)
            let overlap = open.reduce(0) { $0 + ($1.intersection(with: span)?.duration ?? 0) }
            guard overlap > 0 else { continue }
            let label = cleaned(session.label) ?? cleaned(session.category) ?? unlabeledFocus
            let key = FreeTimeLog.key(label)
            seconds[key, default: (label, 0)].seconds += min(overlap, session.focusedSeconds)
            open = subtract([span], from: open)
        }
        let focus = seconds.values
            .map { Focus(label: $0.label, minutes: Int(($0.seconds / 60).rounded())) }
            .filter { $0.minutes > 0 }
            .sorted { $0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.label < $1.label }

        let activeMinutes = Int((window.duration / 60).rounded())
        let calendarMinutes = Int((busy.reduce(0) { $0 + $1.duration } / 60).rounded())
        let focusMinutes = focus.reduce(0) { $0 + $1.minutes }
        let dayStart = calendar.startOfDay(for: day)
        let loggedMinutes = logged.filter { calendar.isDate($0.day, inSameDayAs: dayStart) }.reduce(0) { $0 + $1.minutes }
        var result = FreeTimeDayOverview(day: dayStart, activeMinutes: activeMinutes, calendarMinutes: calendarMinutes, focus: focus,
                                   freeMinutes: max(0, activeMinutes - calendarMinutes - focusMinutes - sleepMinutes - travelMinutes), loggedMinutes: loggedMinutes,
                                   screenTimeMinutes: screenTimeMinutes)
        let fullDay = DayMath.dayInterval(containing: day, calendar: calendar)
        let asleep = IntervalMath.merge(sleep.compactMap { $0.intersection(with: fullDay) })
        result.recordedSleepMinutes = Int((asleep.reduce(0) { $0 + $1.duration } / 60).rounded())
        result.sleepMinutes = sleepMinutes
        result.travelMinutes = travelMinutes
        return result
    }

    /// The label as one tidy line, nil when there is nothing to show.
    static func cleaned(_ text: String?) -> String? {
        guard let text else { return nil }
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty ? nil : String(words.prefix(FreeTimeLog.activityLimit))
    }

    /// `pieces` without the parts covered by `cuts`, however short what is left.
    static func subtract(_ cuts: [DateInterval], from pieces: [DateInterval]) -> [DateInterval] {
        var result = pieces
        for cut in cuts {
            result = result.flatMap { piece -> [DateInterval] in
                guard cut.start < piece.end, piece.start < cut.end else { return [piece] }
                var parts: [DateInterval] = []
                if cut.start > piece.start { parts.append(DateInterval(start: piece.start, end: cut.start)) }
                if cut.end < piece.end { parts.append(DateInterval(start: cut.end, end: piece.end)) }
                return parts
            }
        }
        return result
    }
}
