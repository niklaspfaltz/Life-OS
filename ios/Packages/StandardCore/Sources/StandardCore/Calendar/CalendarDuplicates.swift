import Foundation

/// Finds what is already in the calendar, so adding the same thing twice does not copy it
/// (a suggestion added from the day planner, a time block moved to the calendar).
public enum CalendarDuplicates {
    /// Starts this close together count as the same slot.
    public static let tolerance: TimeInterval = 15 * 60

    /// The entry in `events` with the same title (case, accents and spacing ignored) that starts
    /// within `tolerance` of `start`. All-day entries only match all-day entries of the same day.
    public static func match(title: String, start: Date, isAllDay: Bool = false, in events: [AgendaEvent],
                             calendar: Calendar) -> AgendaEvent? {
        let key = EventClassifier.fold(title)
        guard !key.isEmpty else { return nil }
        return events.first { event in
            guard EventClassifier.fold(event.title) == key else { return false }
            if isAllDay || event.isAllDay {
                return isAllDay && event.isAllDay && calendar.isDate(event.start, inSameDayAs: start)
            }
            return abs(event.start.timeIntervalSince(start)) <= tolerance
        }
    }
}
