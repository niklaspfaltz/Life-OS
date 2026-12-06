import Foundation
import StandardCore
import StandardData

// Seams between the app logic (type-checked on Linux) and Apple frameworks. The concrete
// implementations live in files that import EventKit, HealthKit, UserNotifications,
// WidgetKit and ActivityKit; previews and tests use the `Unavailable…` stand-ins below,
// which report "not connected" rather than pretending to work.

public enum CalendarAccess: Sendable, Equatable {
    case notDetermined, denied, granted, writeOnly
    public var canRead: Bool { self == .granted }
}

public struct CalendarInfo: Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var colorHex: String?
    public var sourceTitle: String
    public var allowsModifications: Bool

    public init(id: String, title: String, colorHex: String?, sourceTitle: String, allowsModifications: Bool) {
        self.id = id
        self.title = title
        self.colorHex = colorHex
        self.sourceTitle = sourceTitle
        self.allowsModifications = allowsModifications
    }
}

/// Apple Calendar through EventKit. Events are read live and never copied into STANDARD.
@MainActor
public protocol CalendarProviding: AnyObject {
    var access: CalendarAccess { get }
    func requestAccess() async -> CalendarAccess
    func calendars() -> [CalendarInfo]
    /// Occurrences in `range` from calendars the user has not hidden. `AgendaEvent.id` is the
    /// stable external id (`BridgePayloadBuilder.externalEventID`).
    func events(in range: DateInterval) -> [AgendaEvent]
    /// Whether `externalID` names an Apple Calendar occurrence this device knows.
    func containsEvent(externalID: String) -> Bool
    /// Creates an event in Apple Calendar. Callers must have the user's confirmation.
    func createEvent(_ draft: EventDraft, calendarID: String?) throws -> AgendaEvent
    /// Changes one occurrence. Callers must have the user's confirmation.
    func updateEvent(externalID: String, patch: EventPatch) throws
}

/// Apple Health through HealthKit (read only).
@MainActor
public protocol HealthProviding: AnyObject {
    var isAvailable: Bool { get }
    func requestAuthorization() async throws
    /// Nights ending in the last `days` days; nil when Health is unavailable.
    func sleepNights(days: Int) async -> [SleepNight]?
    /// Daily aggregates for the last `days` days (today included), oldest first.
    func daySummaries(days: Int) async -> [HealthDaySummary]
}

/// One upcoming occurrence of a STANDARD event that has a reminder. Apple Calendar events
/// keep the alerts set in Apple Calendar; STANDARD does not add its own.
public struct EventReminder: Hashable, Sendable {
    public var eventID: UUID
    public var title: String
    public var start: Date
    public var isAllDay: Bool
    public var minutesBefore: Int

    public init(eventID: UUID, title: String, start: Date, isAllDay: Bool, minutesBefore: Int) {
        self.eventID = eventID
        self.title = title
        self.start = start
        self.isAllDay = isAllDay
        self.minutesBefore = minutesBefore
    }
}

/// Local notifications.
@MainActor
public protocol ReminderScheduling: AnyObject {
    func requestAuthorization() async -> Bool
    /// Replaces all task, habit, event and routine reminders from the current data.
    func reschedule(tasks: [TaskItem], habits: [Habit], events: [EventReminder], preferences: NotificationPreferences,
                    calendar: Calendar)
    func scheduleFocusPhaseEnd(at date: Date, title: String, body: String)
    func cancelFocusAlerts()
    func notifyClaudeRequest(title: String, body: String)
}

/// WidgetKit timeline reloads.
@MainActor
public protocol WidgetReloading: AnyObject {
    func reloadAll()
}

/// The focus Live Activity (ActivityKit).
@MainActor
public protocol FocusActivityPresenting: AnyObject {
    func show(_ state: FocusTimerState, label: String)
    func update(_ state: FocusTimerState)
    func end(_ state: FocusTimerState?)
}

// MARK: Stand-ins (previews, tests, devices without the capability)

@MainActor
public final class UnavailableCalendar: CalendarProviding {
    public init() {}
    public var access: CalendarAccess { .denied }
    public func requestAccess() async -> CalendarAccess { .denied }
    public func calendars() -> [CalendarInfo] { [] }
    public func events(in range: DateInterval) -> [AgendaEvent] { [] }
    public func containsEvent(externalID: String) -> Bool { false }
    public func createEvent(_ draft: EventDraft, calendarID: String?) throws -> AgendaEvent {
        throw ToolWriteError("Apple Calendar is not connected.")
    }
    public func updateEvent(externalID: String, patch: EventPatch) throws {
        throw ToolWriteError("Apple Calendar is not connected.")
    }
}

@MainActor
public final class UnavailableHealth: HealthProviding {
    public init() {}
    public var isAvailable: Bool { false }
    public func requestAuthorization() async throws {}
    public func sleepNights(days: Int) async -> [SleepNight]? { nil }
    public func daySummaries(days: Int) async -> [HealthDaySummary] { [] }
}

@MainActor
public final class SilentReminders: ReminderScheduling {
    public init() {}
    public func requestAuthorization() async -> Bool { false }
    public func reschedule(tasks: [TaskItem], habits: [Habit], events: [EventReminder], preferences: NotificationPreferences,
                           calendar: Calendar) {}
    public func scheduleFocusPhaseEnd(at date: Date, title: String, body: String) {}
    public func cancelFocusAlerts() {}
    public func notifyClaudeRequest(title: String, body: String) {}
}

@MainActor
public final class NoWidgets: WidgetReloading, FocusActivityPresenting {
    public init() {}
    public func reloadAll() {}
    public func show(_ state: FocusTimerState, label: String) {}
    public func update(_ state: FocusTimerState) {}
    public func end(_ state: FocusTimerState?) {}
}

/// Loads the Apple data a feature needs, respecting what the user connected.
@MainActor
public final class ExternalDataLoader {
    private let calendar: CalendarProviding
    private let health: HealthProviding
    private let preferences: PreferencesStore
    private let exporterCalendar: Calendar

    public init(calendar: CalendarProviding, health: HealthProviding, preferences: PreferencesStore, timeCalendar: Calendar = .current) {
        self.calendar = calendar
        self.health = health
        self.preferences = preferences
        self.exporterCalendar = timeCalendar
    }

    /// - Parameter includeHealth: only true when the caller is allowed to use health data
    ///   (on-device display, or Claude with explicit health authorisation).
    public func load(eventWindow: DateInterval?, includeHealth: Bool, healthDays: Int = 30) async -> ExternalData {
        var data = ExternalData()
        if let eventWindow, calendar.access.canRead {
            data.appleEvents = calendar.events(in: eventWindow)
        }
        if includeHealth, preferences.healthConnected, health.isAvailable {
            data.sleepNights = await health.sleepNights(days: healthDays)
            data.healthDays = await health.daySummaries(days: healthDays)
        }
        return data
    }
}
