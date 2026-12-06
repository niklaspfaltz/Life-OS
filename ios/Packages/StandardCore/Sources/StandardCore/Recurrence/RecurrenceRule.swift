import Foundation

/// A recurrence rule for tasks and STANDARD events (a pragmatic subset of RFC 5545).
///
/// * `daily` / `weekly` / `monthly` / `yearly` with an interval ≥ 1.
/// * `weekly` may list weekdays (1 = Sunday … 7 = Saturday, `Calendar` convention).
/// * Monthly rules on the 29th–31st skip months that lack that day (RFC 5545 behaviour);
///   yearly rules on 29 February only occur in leap years.
public struct RecurrenceRule: Codable, Hashable, Sendable {
    public enum Frequency: String, Codable, CaseIterable, Sendable {
        case daily, weekly, monthly, yearly
    }

    public enum End: Codable, Hashable, Sendable {
        case never
        case until(Date)
        case afterOccurrences(Int)
    }

    public var frequency: Frequency
    public var interval: Int
    /// Only used for `.weekly`. Empty means "the weekday of the start date".
    public var weekdays: Set<Int>
    public var end: End

    public init(frequency: Frequency, interval: Int = 1, weekdays: Set<Int> = [], end: End = .never) {
        self.frequency = frequency
        self.interval = max(1, interval)
        self.weekdays = weekdays.filter { (1...7).contains($0) }
        self.end = end
    }

    public static let daily = RecurrenceRule(frequency: .daily)
    public static let weekly = RecurrenceRule(frequency: .weekly)
    public static let weekdaysOnly = RecurrenceRule(frequency: .weekly, weekdays: [2, 3, 4, 5, 6])
    public static let monthly = RecurrenceRule(frequency: .monthly)
    public static let yearly = RecurrenceRule(frequency: .yearly)

    // MARK: Persistence

    /// JSON representation stored in SwiftData (`recurrenceRuleRaw`).
    public var rawValue: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    public init?(rawValue: String?) {
        guard let rawValue, !rawValue.isEmpty else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let value = try? decoder.decode(RecurrenceRule.self, from: Data(rawValue.utf8)) else { return nil }
        self = value
    }

    // MARK: Occurrences

    /// Hard cap on generated candidates to guarantee termination.
    private static let candidateLimit = 200_000

    /// Calls `body` with each occurrence in chronological order, starting with `start`
    /// (if `start` itself matches the rule). Stops when `body` returns false or the rule ends.
    public func enumerateOccurrences(from start: Date, calendar: Calendar, _ body: (Date) -> Bool) {
        var emitted = 0
        var candidates = 0

        func emit(_ date: Date) -> Bool {
            if case .until(let until) = end, date > until { return false }
            if case .afterOccurrences(let count) = end, emitted >= count { return false }
            emitted += 1
            return body(date)
        }

        switch frequency {
        case .daily:
            var step = 0
            while candidates < Self.candidateLimit {
                candidates += 1
                guard let date = calendar.date(byAdding: .day, value: step * interval, to: start) else { return }
                if !emit(date) { return }
                step += 1
            }

        case .weekly:
            let startWeekday = calendar.component(.weekday, from: start)
            let days = weekdays.isEmpty ? [startWeekday] : weekdays.sorted()
            let weekStart = DayMath.weekInterval(containing: start, calendar: calendar).start
            let time = calendar.dateComponents([.hour, .minute, .second], from: start)
            var week = 0
            while candidates < Self.candidateLimit {
                guard let thisWeek = calendar.date(byAdding: .weekOfYear, value: week * interval, to: weekStart) else { return }
                for weekday in orderedWeekdays(days, firstWeekday: calendar.firstWeekday) {
                    candidates += 1
                    let offset = (weekday - calendar.firstWeekday + 7) % 7
                    guard let day = calendar.date(byAdding: .day, value: offset, to: thisWeek),
                          let date = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0,
                                                   second: time.second ?? 0, of: day) else { continue }
                    if date < start { continue }
                    if !emit(date) { return }
                }
                week += 1
            }

        case .monthly, .yearly:
            let component: Calendar.Component = frequency == .monthly ? .month : .year
            let wanted = calendar.dateComponents([.month, .day], from: start)
            var step = 0
            while candidates < Self.candidateLimit {
                candidates += 1
                guard let date = calendar.date(byAdding: component, value: step * interval, to: start) else { return }
                step += 1
                // `date(byAdding:)` clamps 31 Jan + 1 month to 28/29 Feb; skip such clamped dates.
                let got = calendar.dateComponents([.month, .day], from: date)
                if got.day != wanted.day { continue }
                if frequency == .yearly && got.month != wanted.month { continue }
                if !emit(date) { return }
            }
        }
    }

    private func orderedWeekdays(_ days: [Int], firstWeekday: Int) -> [Int] {
        days.sorted { ($0 - firstWeekday + 7) % 7 < ($1 - firstWeekday + 7) % 7 }
    }

    /// Occurrences that fall inside `interval` (start inclusive, end exclusive).
    public func occurrences(from start: Date, in interval: DateInterval, calendar: Calendar, limit: Int = 500) -> [Date] {
        var result: [Date] = []
        enumerateOccurrences(from: start, calendar: calendar) { date in
            if date >= interval.end { return false }
            if date >= interval.start { result.append(date) }
            return result.count < limit
        }
        return result
    }

    /// The first occurrence strictly after `date`.
    public func nextOccurrence(after date: Date, start: Date, calendar: Calendar) -> Date? {
        var next: Date?
        enumerateOccurrences(from: start, calendar: calendar) { candidate in
            if candidate > date {
                next = candidate
                return false
            }
            return true
        }
        return next
    }

    /// Next due date for a recurring task after it was completed.
    /// Uses the later of the current due date and the completion time, so completing an
    /// overdue daily task does not create another overdue instance.
    public func nextDueDate(currentDue: Date, completedAt: Date, calendar: Calendar) -> Date? {
        nextOccurrence(after: max(currentDue, completedAt), start: currentDue, calendar: calendar)
    }

    /// Short English summary, e.g. "Every 2 weeks on Mon, Wed". UI layers localise via keys.
    public var summary: String {
        let unit: String
        switch frequency {
        case .daily: unit = interval == 1 ? "Every day" : "Every \(interval) days"
        case .weekly: unit = interval == 1 ? "Every week" : "Every \(interval) weeks"
        case .monthly: unit = interval == 1 ? "Every month" : "Every \(interval) months"
        case .yearly: unit = interval == 1 ? "Every year" : "Every \(interval) years"
        }
        if frequency == .weekly && !weekdays.isEmpty {
            if weekdays == [2, 3, 4, 5, 6] && interval == 1 { return "Every weekday" }
            let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
            let list = weekdays.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { names[$0 - 1] }.joined(separator: ", ")
            return "\(unit) on \(list)"
        }
        return unit
    }
}
