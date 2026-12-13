import Foundation
import StandardCore
import StandardData
import StandardShared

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
    /// Whether `events(in:)` can return anything (Apple Calendar access, or subscribed calendars).
    var providesEvents: Bool { get }
    /// Occurrences in `range` from calendars the user has not hidden. `AgendaEvent.id` is the
    /// stable external id (`BridgePayloadBuilder.externalEventID`).
    func events(in range: DateInterval) -> [AgendaEvent]
    /// Whether `externalID` names an Apple Calendar occurrence this device knows.
    func containsEvent(externalID: String) -> Bool
    /// Creates an event in Apple Calendar. Callers must have the user's confirmation.
    func createEvent(_ draft: EventDraft, calendarID: String?) throws -> AgendaEvent
    /// Changes one occurrence. Callers must have the user's confirmation.
    func updateEvent(externalID: String, patch: EventPatch) throws
    /// Asks the calendar accounts to fetch what changed on their servers (pull to refresh).
    /// What they bring arrives later, as a change.
    func refreshSources()
}

public extension CalendarProviding {
    var providesEvents: Bool { access.canRead }
    func refreshSources() {}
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

/// A one-off reminder at a set time (prayer times and other computed moments).
public struct TimedReminder: Hashable, Sendable {
    public let id: String
    public let date: Date
    public let title: String
    public let body: String
    public let link: DeepLink

    public init(id: String, date: Date, title: String, body: String, link: DeepLink) {
        self.id = id
        self.date = date
        self.title = title
        self.body = body
        self.link = link
    }
}

/// Local notifications.
@MainActor
public protocol ReminderScheduling: AnyObject {
    func requestAuthorization() async -> Bool
    /// Replaces all task, habit, event and routine reminders from the current data.
    func reschedule(tasks: [TaskItem], habits: [Habit], events: [EventReminder], preferences: NotificationPreferences,
                    journal: JournalSchedule, timed: [TimedReminder], calendar: Calendar)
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

/// An open reminder from Apple Reminders, shown read-only in the planner.
public struct AppleReminder: Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var due: Date?
    /// False for reminders due on a day without a time.
    public var dueHasTime: Bool
    public var listTitle: String
    public var listColorHex: String?
    /// EventKit priority: 0 none, 1–4 high, 5 medium, 6–9 low.
    public var priority: Int

    public init(id: String, title: String, due: Date?, dueHasTime: Bool, listTitle: String, listColorHex: String?, priority: Int) {
        self.id = id
        self.title = title
        self.due = due
        self.dueHasTime = dueHasTime
        self.listTitle = listTitle
        self.listColorHex = listColorHex
        self.priority = priority
    }

    public func isOverdue(now: Date, calendar: Calendar) -> Bool {
        guard let due else { return false }
        return dueHasTime ? due < now : due < calendar.startOfDay(for: now)
    }
}

/// Apple Reminders through EventKit, read only: STANDARD never changes or deletes them.
@MainActor
public protocol AppleRemindersProviding: AnyObject {
    var remindersAccess: CalendarAccess { get }
    func requestRemindersAccess() async -> CalendarAccess
    /// Open reminders due before `end`; with `start` nil, overdue ones are included.
    func openReminders(dueFrom start: Date?, to end: Date) async -> [AppleReminder]
}

/// What the device can use to confirm the owner (LocalAuthentication).
public enum DeviceAuthAvailability: Equatable, Sendable {
    case faceID, touchID, opticID
    /// No biometrics enrolled; the device passcode works.
    case passcode
    /// No passcode set (or the capability is missing): a lock cannot be offered.
    case unavailable(String)

    public var isAvailable: Bool {
        if case .unavailable = self { return false }
        return true
    }

    /// "Face ID", "Touch ID", "Optic ID" or "passcode".
    public var methodName: String {
        switch self {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        case .passcode, .unavailable: "passcode"
        }
    }
}

public enum DeviceAuthResult: Equatable, Sendable {
    case success
    case cancelled
    case failed(String)
}

/// Confirms the device owner with biometrics, falling back to the device passcode.
@MainActor
public protocol DeviceAuthenticating: AnyObject {
    func availability() -> DeviceAuthAvailability
    func authenticate(reason: String) async -> DeviceAuthResult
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
                           journal: JournalSchedule, timed: [TimedReminder], calendar: Calendar) {}
    public func scheduleFocusPhaseEnd(at date: Date, title: String, body: String) {}
    public func cancelFocusAlerts() {}
    public func notifyClaudeRequest(title: String, body: String) {}
}

@MainActor
public final class NoAppleReminders: AppleRemindersProviding {
    public init() {}
    public var remindersAccess: CalendarAccess { .denied }
    public func requestRemindersAccess() async -> CalendarAccess { .denied }
    public func openReminders(dueFrom start: Date?, to end: Date) async -> [AppleReminder] { [] }
}

@MainActor
public final class UnavailableAuthenticator: DeviceAuthenticating {
    public init() {}
    public func availability() -> DeviceAuthAvailability { .unavailable("This device cannot confirm its owner.") }
    public func authenticate(reason: String) async -> DeviceAuthResult { .failed("This device cannot confirm its owner.") }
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
    /// What Claude may see of mail (set by `AppModel`); records are built only with Claude's Mail access.
    public var mail: (@MainActor () -> MailShare)?

    public init(calendar: CalendarProviding, health: HealthProviding, preferences: PreferencesStore, timeCalendar: Calendar = .current) {
        self.calendar = calendar
        self.health = health
        self.preferences = preferences
        self.exporterCalendar = timeCalendar
    }

    /// - Parameter includeHealth: only true when the caller is allowed to use health data
    ///   (on-device display, or Claude with explicit health authorisation).
    public func load(eventWindow: DateInterval?, includeHealth: Bool, healthDays: Int = 30) async -> ExternalData {
        var data = ExternalData(appLayout: preferences.layout, layoutHistory: preferences.layoutHistory, planning: preferences.planning,
                                freeTime: preferences.freeTime, mail: mail?())
        if let eventWindow, calendar.providesEvents {
            data.appleEvents = calendar.events(in: eventWindow)
        }
        if includeHealth, preferences.healthConnected, health.isAvailable {
            data.sleepNights = await health.sleepNights(days: healthDays)
            data.healthDays = await health.daySummaries(days: healthDays)
        }
        return data
    }
}
