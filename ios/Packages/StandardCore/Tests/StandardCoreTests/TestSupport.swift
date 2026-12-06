import Foundation
@testable import StandardCore

/// Deterministic calendar for tests: Gregorian, Europe/Berlin (has DST), weeks start Monday.
let testCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    calendar.locale = Locale(identifier: "en_US_POSIX")
    calendar.firstWeekday = 2
    return calendar
}()

/// Builds a date in the test calendar.
func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    return testCalendar.date(from: components)!
}

func interval(_ start: Date, _ end: Date) -> DateInterval { DateInterval(start: start, end: end) }
