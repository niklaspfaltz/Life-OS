import Foundation
import Observation
import StandardCore

public enum AppearancePreference: String, Codable, CaseIterable, Sendable {
    case system, light, dark
    public var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

public struct NotificationPreferences: Codable, Hashable, Sendable {
    public var taskReminders = true
    public var habitReminders = true
    /// Minutes after midnight for the morning planning reminder; nil = off.
    public var morningPlanMinutes: Int? = nil
    /// Minutes after midnight for the evening journal reminder; nil = off.
    public var journalReminderMinutes: Int? = nil
    public var focusPhaseAlerts = true
    public init() {}
}

public struct PlannerPreferences: Codable, Hashable, Sendable {
    public var dayStartMinutes = 8 * 60
    public var dayEndMinutes = 18 * 60
    public var settings = PlannerSettings()
    /// Apple calendars the user hid from STANDARD (EventKit calendar identifiers).
    public var hiddenCalendarIDs: Set<String> = []
    /// Apple calendar new events go to when the user chooses Apple Calendar; nil = system default.
    public var defaultAppleCalendarID: String? = nil
    public init() {}
}

/// Preferences (docs/ARCHITECTURE.md §5.3). Stored in the App Group's `UserDefaults`.
/// Cosmetic preferences are mirrored to iCloud key-value storage so they follow the user
/// to other devices; security-relevant ones (Claude permissions, the bridge device role)
/// stay on this device and are sent to the backend explicitly.
@MainActor
@Observable
public final class PreferencesStore {
    private enum Key: String, CaseIterable {
        case displayName, appearance, dashboardLayout, tabConfiguration, planner, focus, journalSerif, notifications
        case iCloudSync, onboardingCompleted, claudePermissions, handlesClaudeRequests, healthConnected, calendarConnected
        case assistantSuggestionsEnabled, journalLockEnabled, showAppleReminders

        /// Synced through iCloud key-value storage.
        var isSynced: Bool {
            switch self {
            case .displayName, .appearance, .dashboardLayout, .tabConfiguration, .planner, .focus, .journalSerif: true
            default: false
            }
        }
    }

    public var displayName: String { didSet { store(displayName, .displayName) } }
    public var appearance: AppearancePreference { didSet { store(appearance, .appearance) } }
    public var dashboardLayout: DashboardLayout { didSet { store(dashboardLayout, .dashboardLayout) } }
    public var tabConfiguration: TabConfiguration { didSet { store(tabConfiguration, .tabConfiguration) } }
    public var planner: PlannerPreferences { didSet { store(planner, .planner) } }
    public var focus: FocusConfiguration { didSet { store(focus, .focus) } }
    public var journalSerif: Bool { didSet { store(journalSerif, .journalSerif) } }
    public var notifications: NotificationPreferences { didSet { store(notifications, .notifications) } }
    /// Takes effect at the next launch (the store is opened once).
    public var iCloudSync: Bool { didSet { store(iCloudSync, .iCloudSync) } }
    public var onboardingCompleted: Bool { didSet { store(onboardingCompleted, .onboardingCompleted) } }
    public var claudePermissions: ClaudePermissions { didSet { store(claudePermissions, .claudePermissions) } }
    /// Whether this device applies commands from external Claude clients. Only one device
    /// should; it is set when external access is turned on here.
    public var handlesClaudeRequests: Bool { didSet { store(handlesClaudeRequests, .handlesClaudeRequests) } }
    /// The user connected Apple Health in STANDARD (read authorisation itself is not observable).
    public var healthConnected: Bool { didSet { store(healthConnected, .healthConnected) } }
    public var calendarConnected: Bool { didSet { store(calendarConnected, .calendarConnected) } }
    public var assistantSuggestionsEnabled: Bool { didSet { store(assistantSuggestionsEnabled, .assistantSuggestionsEnabled) } }
    /// The journal needs Face ID / passcode to open (this device only; see JournalLock).
    public var journalLockEnabled: Bool { didSet { store(journalLockEnabled, .journalLockEnabled) } }
    /// Show Apple Reminders in the planner (needs Reminders access on this device).
    public var showAppleReminders: Bool { didSet { store(showAppleReminders, .showAppleReminders) } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let cloud: KeyValueMirror?
    @ObservationIgnored private var isApplyingRemote = false

    public init(defaults: UserDefaults? = nil, cloud: KeyValueMirror? = nil) {
        let defaults = defaults ?? UserDefaults(suiteName: StandardIdentifiersData.appGroup) ?? .standard
        self.defaults = defaults
        self.cloud = cloud
        func load<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
            guard let data = defaults.data(forKey: key.rawValue) else { return nil }
            return try? JSONDecoder().decode(type, from: data)
        }
        displayName = load(String.self, .displayName) ?? ""
        appearance = load(AppearancePreference.self, .appearance) ?? .system
        dashboardLayout = load(DashboardLayout.self, .dashboardLayout) ?? .default
        tabConfiguration = load(TabConfiguration.self, .tabConfiguration) ?? .default
        planner = load(PlannerPreferences.self, .planner) ?? PlannerPreferences()
        focus = load(FocusConfiguration.self, .focus) ?? FocusConfiguration()
        journalSerif = load(Bool.self, .journalSerif) ?? true
        notifications = load(NotificationPreferences.self, .notifications) ?? NotificationPreferences()
        iCloudSync = load(Bool.self, .iCloudSync) ?? true
        onboardingCompleted = load(Bool.self, .onboardingCompleted) ?? false
        claudePermissions = load(ClaudePermissions.self, .claudePermissions) ?? .default
        handlesClaudeRequests = load(Bool.self, .handlesClaudeRequests) ?? false
        healthConnected = load(Bool.self, .healthConnected) ?? false
        calendarConnected = load(Bool.self, .calendarConnected) ?? false
        assistantSuggestionsEnabled = load(Bool.self, .assistantSuggestionsEnabled) ?? true
        journalLockEnabled = load(Bool.self, .journalLockEnabled) ?? false
        showAppleReminders = load(Bool.self, .showAppleReminders) ?? false
        cloud?.onExternalChange = { [weak self] keys in
            MainActor.assumeIsolated { self?.applyRemote(keys) }
        }
    }

    /// Working hours of `day` as an interval (used by the planner and free-slot search).
    public func workWindow(on day: Date, calendar: Calendar) -> DateInterval {
        let start = DayMath.date(on: day, minutesSinceMidnight: planner.dayStartMinutes, calendar: calendar)
        let end = DayMath.date(on: day, minutesSinceMidnight: max(planner.dayEndMinutes, planner.dayStartMinutes + 15), calendar: calendar)
        return DateInterval(start: start, end: end)
    }

    /// Erases every preference (Settings → Delete all data).
    public func reset() {
        for key in Key.allCases { defaults.removeObject(forKey: key.rawValue) }
        displayName = ""
        appearance = .system
        dashboardLayout = .default
        tabConfiguration = .default
        planner = PlannerPreferences()
        focus = FocusConfiguration()
        journalSerif = true
        notifications = NotificationPreferences()
        onboardingCompleted = false
        claudePermissions = .default
        handlesClaudeRequests = false
        healthConnected = false
        calendarConnected = false
        assistantSuggestionsEnabled = true
        journalLockEnabled = false
        showAppleReminders = false
    }

    private func store<T: Encodable>(_ value: T, _ key: Key) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key.rawValue)
        if key.isSynced, !isApplyingRemote { cloud?.set(data, forKey: key.rawValue) }
    }

    private func applyRemote(_ keys: [String]) {
        guard let cloud else { return }
        isApplyingRemote = true
        defer { isApplyingRemote = false }
        let decoder = JSONDecoder()
        for raw in keys {
            guard let key = Key(rawValue: raw), key.isSynced, let data = cloud.data(forKey: raw) else { continue }
            switch key {
            case .displayName: if let v = try? decoder.decode(String.self, from: data) { displayName = v }
            case .appearance: if let v = try? decoder.decode(AppearancePreference.self, from: data) { appearance = v }
            case .dashboardLayout: if let v = try? decoder.decode(DashboardLayout.self, from: data) { dashboardLayout = v }
            case .tabConfiguration: if let v = try? decoder.decode(TabConfiguration.self, from: data) { tabConfiguration = v }
            case .planner:
                // Hidden calendars are per device (calendar identifiers differ between devices).
                if var v = try? decoder.decode(PlannerPreferences.self, from: data) {
                    v.hiddenCalendarIDs = planner.hiddenCalendarIDs
                    v.defaultAppleCalendarID = planner.defaultAppleCalendarID
                    planner = v
                }
            case .focus: if let v = try? decoder.decode(FocusConfiguration.self, from: data) { focus = v }
            case .journalSerif: if let v = try? decoder.decode(Bool.self, from: data) { journalSerif = v }
            default: break
            }
        }
    }
}

/// iCloud key-value storage seen through a small protocol (the app passes
/// `UbiquitousKeyValueMirror`; tests and previews pass nothing).
@MainActor
public protocol KeyValueMirror: AnyObject {
    var onExternalChange: (([String]) -> Void)? { get set }
    func set(_ data: Data, forKey key: String)
    func data(forKey key: String) -> Data?
}
