import Foundation

/// When STANDARD asks iOS to wake it in the background (BGAppRefreshTask): before the user's
/// morning, and at most a few hours apart, so what Claude reads about the day (free and busy
/// times, suggestions) is current even when the app has not been opened. iOS picks the actual
/// time and may wait longer.
public enum RefreshSchedule {
    /// 04:30, before the morning planner and the first "what's on today?".
    public static let morningMinutes = 4 * 60 + 30
    public static let maxGap: TimeInterval = 6 * 3600

    public static func nextRun(after now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        var morning = DayMath.date(on: today, minutesSinceMidnight: morningMinutes, calendar: calendar)
        // A run due within a quarter of an hour would only repeat the one that just happened.
        if morning <= now.addingTimeInterval(15 * 60) {
            morning = DayMath.date(on: DayMath.addDays(1, to: today, calendar: calendar), minutesSinceMidnight: morningMinutes,
                                   calendar: calendar)
        }
        return min(morning, now.addingTimeInterval(maxGap))
    }
}
