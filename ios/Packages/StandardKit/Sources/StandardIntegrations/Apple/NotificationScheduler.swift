import Foundation
import StandardCore
import StandardData
import StandardShared
import UserNotifications

/// Local notifications for task due times, event, habit, routine and prayer reminders, focus phases and
/// Claude requests. iOS keeps at most 64 pending requests per app, so reminders are planned
/// for the next 7 days, earliest first, and re-planned whenever data changes or the app opens.
@MainActor
public final class NotificationScheduler: ReminderScheduling {
    private let center = UNUserNotificationCenter.current()
    private var pendingWork: Task<Void, Never>?

    /// Identifiers this class owns (everything else is left alone).
    private enum Prefix {
        static let task = "task."
        static let habit = "habit."
        static let event = "event."
        static let routine = "routine."
        static let timed = "timed."
        static let focus = "focus.phase"
        static let claude = "claude.request"
    }

    private static let budget = 60
    private static let horizonDays = 7

    public init() {}

    public func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    public func reschedule(tasks: [TaskItem], habits: [Habit], events: [EventReminder], preferences: NotificationPreferences,
                           journal: JournalSchedule, timed: [TimedReminder], calendar: Calendar) {
        let now = Date()
        let horizon = calendar.date(byAdding: .day, value: Self.horizonDays, to: now)!
        var planned: [(date: Date, request: UNNotificationRequest)] = []

        if preferences.taskReminders {
            for task in tasks where !task.isCompleted {
                guard let due = task.dueDate, task.dueHasTime || task.reminderOffsetMinutes != nil else { continue }
                let base = task.dueHasTime ? due : DayMath.date(on: due, minutesSinceMidnight: 9 * 60, calendar: calendar)
                let fire = base.addingTimeInterval(-Double(task.reminderOffsetMinutes ?? 0) * 60)
                guard fire > now, fire < horizon else { continue }
                let content = Self.content(title: task.title,
                                           body: task.dueHasTime ? "Due \(due.formatted(date: .omitted, time: .shortened))" : "Due today",
                                           link: .task(task.id), category: "TASK")
                planned.append((fire, request(Prefix.task + task.id.uuidString, content, fire, calendar)))
            }
        }

        // Event reminders were set on the event itself, so they do not depend on a preference.
        for event in events {
            let base = event.isAllDay
                ? DayMath.date(on: event.start, minutesSinceMidnight: 9 * 60, calendar: calendar)
                : event.start
            let fire = base.addingTimeInterval(-Double(event.minutesBefore) * 60)
            guard fire > now, fire < horizon else { continue }
            let body = event.isAllDay
                ? "All day · \(event.start.formatted(date: .abbreviated, time: .omitted))"
                : "Starts \(event.start.formatted(date: .omitted, time: .shortened))"
            let content = Self.content(title: event.title, body: body, link: .module(.planner), category: "EVENT")
            let id = Prefix.event + event.eventID.uuidString + "." + String(Int(event.start.timeIntervalSince1970))
            planned.append((fire, request(id, content, fire, calendar)))
        }

        if preferences.habitReminders {
            for habit in habits where !habit.isArchived {
                guard let minutes = habit.reminderMinutesAfterMidnight else { continue }
                for offset in 0..<Self.horizonDays {
                    let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
                    guard habit.schedule.isScheduled(on: day, calendar: calendar), !habit.isDone(on: day, calendar: calendar) else { continue }
                    let fire = DayMath.date(on: day, minutesSinceMidnight: minutes, calendar: calendar)
                    guard fire > now else { continue }
                    let content = Self.content(title: habit.name, body: habit.schedule.summary, link: .habit(habit.id), category: "HABIT")
                    let id = Prefix.habit + habit.id.uuidString + "." + DayMath.dayKey(day, calendar: calendar)
                    planned.append((fire, request(id, content, fire, calendar)))
                }
            }
        }

        for reminder in timed where reminder.date > now && reminder.date < horizon {
            let content = Self.content(title: reminder.title, body: reminder.body, link: reminder.link, category: "TIMED")
            planned.append((reminder.date, request(Prefix.timed + reminder.id, content, reminder.date, calendar)))
        }

        planned.sort { $0.date < $1.date }
        var requests = planned.prefix(Self.budget - 3).map(\.request)

        // Daily routines repeat on their own, so they need no re-planning.
        if let minutes = preferences.morningPlanMinutes {
            requests.append(repeating(Prefix.routine + "morning", minutes: minutes,
                                      content: Self.content(title: "Plan your day", body: "Take a minute to shape today.", link: .dayPlanner)))
        }
        for (moment, minutes) in journal.reminderTimes {
            let content = moment == .morning
                ? Self.content(title: "Morning page", body: "A few lines on what matters today.", link: .journal(.morning))
                : Self.content(title: "Evening reflection", body: "How did today go, and what did you do with your free time?",
                               link: .journal(.evening))
            requests.append(repeating(Prefix.routine + "journal." + moment.rawValue, minutes: minutes, content: content))
        }

        pendingWork?.cancel()
        pendingWork = Task { [center] in
            guard await Self.isAuthorized(center), !Task.isCancelled else { return }
            let existing = await center.pendingNotificationRequests().map(\.identifier)
                .filter { id in [Prefix.task, Prefix.habit, Prefix.event, Prefix.routine, Prefix.timed].contains { id.hasPrefix($0) } }
            center.removePendingNotificationRequests(withIdentifiers: existing)
            for request in requests where !Task.isCancelled {
                try? await center.add(request)
            }
        }
    }

    public func scheduleFocusPhaseEnd(at date: Date, title: String, body: String) {
        let interval = date.timeIntervalSinceNow
        guard interval > 1 else { return }
        let content = Self.content(title: title, body: body, link: .module(.focus))
        content.interruptionLevel = .timeSensitive
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        center.add(UNNotificationRequest(identifier: Prefix.focus, content: content, trigger: trigger))
    }

    public func cancelFocusAlerts() {
        center.removePendingNotificationRequests(withIdentifiers: [Prefix.focus])
        center.removeDeliveredNotifications(withIdentifiers: [Prefix.focus])
    }

    public func notifyClaudeRequest(title: String, body: String) {
        let content = Self.content(title: title, body: body, link: .claudeRequests)
        center.add(UNNotificationRequest(identifier: Prefix.claude, content: content, trigger: nil))
    }

    // MARK: Private

    private static func isAuthorized(_ center: UNUserNotificationCenter) async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional || status == .ephemeral
    }

    private static func content(title: String, body: String, link: DeepLink, category: String? = nil) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["link": link.url.absoluteString]
        if let category { content.categoryIdentifier = category }
        return content
    }

    private func request(_ id: String, _ content: UNNotificationContent, _ date: Date, _ calendar: Calendar) -> UNNotificationRequest {
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return UNNotificationRequest(identifier: id, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
    }

    private func repeating(_ id: String, minutes: Int, content: UNNotificationContent) -> UNNotificationRequest {
        let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: minutes / 60, minute: minutes % 60), repeats: true)
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }
}
