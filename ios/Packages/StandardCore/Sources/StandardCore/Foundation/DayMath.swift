import Foundation

/// Calendar-day helpers. Every function takes an explicit `Calendar` so the
/// logic is deterministic in tests and respects the user's time zone.
public enum DayMath {
    public static func startOfDay(_ date: Date, calendar: Calendar) -> Date {
        calendar.startOfDay(for: date)
    }

    /// The half-open interval [start of day, start of next day).
    public static func dayInterval(containing date: Date, calendar: Calendar) -> DateInterval {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return DateInterval(start: start, end: end)
    }

    public static func addDays(_ days: Int, to date: Date, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date.addingTimeInterval(TimeInterval(days) * 86_400)
    }

    /// Whole calendar days from `from` to `to` (negative if `to` is earlier).
    public static func daysBetween(_ from: Date, _ to: Date, calendar: Calendar) -> Int {
        let a = calendar.startOfDay(for: from)
        let b = calendar.startOfDay(for: to)
        return calendar.dateComponents([.day], from: a, to: b).day ?? 0
    }

    /// Interval of the week containing `date`, honouring `calendar.firstWeekday`.
    public static func weekInterval(containing date: Date, calendar: Calendar) -> DateInterval {
        if let interval = calendar.dateInterval(of: .weekOfYear, for: date) {
            return interval
        }
        let start = calendar.startOfDay(for: date)
        return DateInterval(start: start, duration: 7 * 86_400)
    }

    public static func monthInterval(containing date: Date, calendar: Calendar) -> DateInterval {
        if let interval = calendar.dateInterval(of: .month, for: date) {
            return interval
        }
        return dayInterval(containing: date, calendar: calendar)
    }

    /// The start of every day in `interval` (start inclusive, end exclusive).
    public static func days(in interval: DateInterval, calendar: Calendar) -> [Date] {
        var result: [Date] = []
        var cursor = calendar.startOfDay(for: interval.start)
        while cursor < interval.end {
            result.append(cursor)
            cursor = addDays(1, to: cursor, calendar: calendar)
        }
        return result
    }

    /// `YYYY-MM-DD` in the calendar's time zone.
    public static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Parses `YYYY-MM-DD` into the start of that day in the calendar's time zone.
    public static func parseDayKey(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let date = calendar.date(from: components) else { return nil }
        // Reject rolled-over dates such as 2026-02-31.
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return date
    }

    /// Minutes since local midnight.
    public static func minutesSinceMidnight(_ date: Date, calendar: Calendar) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// The date on `day` at `minutes` past midnight.
    public static func date(on day: Date, minutesSinceMidnight minutes: Int, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: day)
        return calendar.date(byAdding: .minute, value: minutes, to: start) ?? start.addingTimeInterval(TimeInterval(minutes) * 60)
    }

    /// Parses `HH:mm` into minutes since midnight.
    public static func parseClockTime(_ text: String) -> Int? {
        let parts = text.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        return h * 60 + m
    }
}

/// ISO 8601 parsing/formatting that works identically on Apple platforms and Linux.
public enum ISODate {
    /// Parses a full date-time (`2026-03-01T09:00:00+01:00`, fractional seconds optional)
    /// or a date (`2026-03-01`, interpreted as start of day in `calendar`).
    public static func parse(_ text: String, calendar: Calendar) -> Date? {
        if text.count == 10 {
            return DayMath.parseDayKey(text, calendar: calendar)
        }
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            return date
        }
        return try? Date(text, strategy: Date.ISO8601FormatStyle())
    }

    /// `2026-06-10T12:00:00+02:00` (or `…Z` for UTC), whole seconds. Deterministic on every platform.
    public static func format(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let base = String(format: "%04d-%02d-%02dT%02d:%02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0,
                          c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        let offset = timeZone.secondsFromGMT(for: date)
        if offset == 0 { return base + "Z" }
        let magnitude = abs(offset)
        return base + (offset < 0 ? "-" : "+") + String(format: "%02d:%02d", magnitude / 3600, (magnitude % 3600) / 60)
    }
}
