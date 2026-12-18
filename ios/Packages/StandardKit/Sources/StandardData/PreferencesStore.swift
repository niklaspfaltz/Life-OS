import Foundation
import Observation
import StandardCore

public struct NotificationPreferences: Codable, Hashable, Sendable {
    public var taskReminders = true
    public var habitReminders = true
    /// Minutes after midnight for the morning planning reminder; nil = off.
    public var morningPlanMinutes: Int? = nil
    /// Earlier builds' evening journal reminder; read once into `JournalSchedule`.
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
        case displayName, appearance, accent, density, layoutHistory, dashboardLayout, tabConfiguration, planner, focus, journalSerif
        case calmMode
        case planning, morningPlannerShownDay, freeTime
        case journalStyle, journalSchedule, eveningReflectionShownDay, guideVersionSeen, calendarSubscriptions, mailAccounts, mailDismissed, mailSettings
        case notifications
        case featureReminders
        case cleanUpKept
        case iCloudSync, onboardingCompleted, claudePermissions, handlesClaudeRequests, claudeRoutine, healthConnected, calendarConnected
        case journalLockEnabled, showAppleReminders, eventDismissals, standby, weatherPlace, weatherFollowsLocation, temperatureUnit, transitRoutes, mapThemeID, savedPlaces, offlineMaps, faith, photoOfDayReminder, screenTime

        /// Synced through iCloud key-value storage.
        var isSynced: Bool {
            switch self {
            case .displayName, .appearance, .accent, .density, .layoutHistory, .dashboardLayout, .tabConfiguration, .planner, .focus,
                 .planning, .morningPlannerShownDay, .freeTime, .journalStyle, .journalSchedule, .eveningReflectionShownDay: true
            default: false
            }
        }
    }

    public var displayName: String { didSet { store(displayName, .displayName) } }
    public var appearance: AppearancePreference { didSet { store(appearance, .appearance); layoutDidChange() } }
    public var accent: AccentPreset { didSet { store(accent, .accent); layoutDidChange() } }
    public var density: LayoutDensity { didSet { store(density, .density); layoutDidChange() } }
    public var calmMode: Bool { didSet { store(calmMode, .calmMode) } }
    public var dashboardLayout: DashboardLayout { didSet { store(dashboardLayout, .dashboardLayout); layoutDidChange() } }
    public var tabConfiguration: TabConfiguration { didSet { store(tabConfiguration, .tabConfiguration); layoutDidChange() } }
    /// Look-and-layout changes Claude made with the user's approval, for undo.
    public var layoutHistory: AppLayoutHistory { didSet { store(layoutHistory, .layoutHistory); layoutDidChange() } }
    public var planner: PlannerPreferences { didSet { store(planner, .planner) } }
    /// What calendar entries mean, liked and turned-down ideas, the morning planner (see PlanningProfile).
    public var planning: PlanningProfile { didSet { store(planning, .planning); onPlanningChange?() } }
    /// Which free-time activities count as productive: Claude's ratings and the user's own.
    public var freeTime: FreeTimeProfile { didSet { store(freeTime, .freeTime); onFreeTimeChange?() } }
    /// Day key of the morning the day planner last opened by itself (synced, so it opens once
    /// per morning, not once per device).
    public var morningPlannerShownDay: String? { didSet { store(morningPlannerShownDay, .morningPlannerShownDay) } }
    public var focus: FocusConfiguration { didSet { store(focus, .focus) } }
    /// The journal's paper, ink and type (Settings → Journal, or the app guide).
    public var journalStyle: JournalStyle { didSet { store(journalStyle, .journalStyle) } }
    /// Serif type in Knowledge and on Home follows the journal style.
    public var journalSerif: Bool { journalStyle.typeface == .serif }
    /// Mornings, evenings or both, the times, reminders and the evening reflection.
    public var journalSchedule: JournalSchedule { didSet { store(journalSchedule, .journalSchedule) } }
    /// Day key of the evening the reflection last opened by itself (synced: once per evening).
    public var eveningReflectionShownDay: String? { didSet { store(eveningReflectionShownDay, .eveningReflectionShownDay) } }
    /// The version of the app guide the user went through; the guide opens again when a
    /// newer one explains new features (this device only).
    public var guideVersionSeen: Int { didSet { store(guideVersionSeen, .guideVersionSeen) } }
    /// Calendars subscribed to by link. Device only: their links are in this device's Keychain.
    public var calendarSubscriptions: [CalendarSubscription] { didSet { store(calendarSubscriptions, .calendarSubscriptions) } }
    /// Mailboxes read for "Waiting for your reply" (device only; passwords are in the Keychain).
    public var mailAccounts: [MailAccount] { didSet { store(mailAccounts, .mailAccounts) } }
    /// Waiting messages the user set aside on Home (`MailWaitingMessage.id`), device only.
    public var mailDismissed: [String] { didSet { store(mailDismissed, .mailDismissed) } }
    /// The mailbox mail is sent from and the app drafts open in (device only: mailboxes are).
    public var mailSettings: MailPreferences { didSet { store(mailSettings, .mailSettings) } }
    public var notifications: NotificationPreferences { didSet { store(notifications, .notifications) } }
    /// Switches of the notifications Clean up and later features send, all off until turned on. Device only.
    public var featureReminders: FeatureReminders { didSet { store(featureReminders, .featureReminders); onTimedRemindersChange?() } }
    /// Items Clean up keeps out of its list (`CleanUpItem.id`), until when. Device only.
    public var cleanUpKept: [String: Date] { didSet { store(cleanUpKept, .cleanUpKept); onTimedRemindersChange?() } }
    /// Takes effect at the next launch (the store is opened once).
    public var iCloudSync: Bool { didSet { store(iCloudSync, .iCloudSync) } }
    public var onboardingCompleted: Bool { didSet { store(onboardingCompleted, .onboardingCompleted) } }
    public var claudePermissions: ClaudePermissions { didSet { store(claudePermissions, .claudePermissions) } }
    /// Whether this device applies commands from external Claude clients. Only one device
    /// should; it is set when external access is turned on here.
    public var handlesClaudeRequests: Bool { didSet { store(handlesClaudeRequests, .handlesClaudeRequests) } }
    /// Times and steps of the routine the user's Claude runs as scheduled tasks (device only).
    public var claudeRoutine: ClaudeRoutine { didSet { store(claudeRoutine, .claudeRoutine) } }
    /// The user connected Apple Health in STANDARD (read authorisation itself is not observable).
    public var healthConnected: Bool { didSet { store(healthConnected, .healthConnected) } }
    public var calendarConnected: Bool { didSet { store(calendarConnected, .calendarConnected) } }
    /// The journal needs Face ID / passcode to open (this device only; see JournalLock).
    public var journalLockEnabled: Bool { didSet { store(journalLockEnabled, .journalLockEnabled) } }
    /// Show Apple Reminders in the planner (needs Reminders access on this device).
    public var showAppleReminders: Bool { didSet { store(showAppleReminders, .showAppleReminders) } }
    /// Screen time methods, daily logs and mindful pauses. Device only.
    public var screenTime: ScreenTimeSettings { didSet { store(screenTime, .screenTime); onTimedRemindersChange?() } }
    /// Minutes after midnight for the photo-of-the-day reminder; nil is off. Device only.
    public var photoOfDayReminder: Int? { didSet { store(photoOfDayReminder, .photoOfDayReminder); onTimedRemindersChange?() } }
    /// Faith and prayer times. Device only: never sent to iCloud, the backend or Claude.
    public var faith: FaithSettings { didSet { store(faith, .faith); onTimedRemindersChange?() } }
    /// Saved offline map areas (images are files). Device only.
    public var offlineMaps: [OfflineMapArea] { didSet { store(offlineMaps, .offlineMaps) } }
    /// Places saved on the map (destinations). Device only.
    public var savedPlaces: [Place] { didSet { store(savedPlaces, .savedPlaces) } }
    /// The map design. Device only.
    public var mapThemeID: String { didSet { store(mapThemeID, .mapThemeID) } }
    /// Saved public transport trips. Device only.
    public var transitRoutes: [TransitRoute] { didSet { store(transitRoutes, .transitRoutes) } }
    /// Units for temperatures.
    public var temperatureUnit: TemperatureUnit { didSet { store(temperatureUnit, .temperatureUnit); onWeatherSettingsChange?() } }
    /// Where the weather is for; nil means weather is off. Device only; only rounded coordinates are ever sent.
    public var weatherPlace: Place? { didSet { store(weatherPlace, .weatherPlace); onWeatherSettingsChange?() } }
    /// The weather follows the device (`weatherPlace` then holds its last rounded position). Device only.
    public var weatherFollowsLocation: Bool { didSet { store(weatherFollowsLocation, .weatherFollowsLocation) } }
    /// Standby screens: pages, night dimming, world clocks. Device only.
    public var standby: StandbySettings { didSet { store(standby, .standby) } }
    /// Calendar entries the user said do not concern them (device only: entry ids differ between devices).
    public var eventDismissals: EventDismissals { didSet { store(eventDismissals, .eventDismissals); onEventDismissalsChange?() } }

    /// Called after any part of the look and layout (or its history) changed, here or on
    /// another device: the app re-shares the layout with Claude and refreshes the widgets.
    @ObservationIgnored public var onLayoutChange: (@MainActor () -> Void)?
    /// Called after the planning profile changed, here or on another device: suggestions are
    /// worked out again and Claude sees the new rules.
    @ObservationIgnored public var onPlanningChange: (@MainActor () -> Void)?
    /// Called after a free-time rating changed, here or on another device: Claude sees it.
    @ObservationIgnored public var onFreeTimeChange: (@MainActor () -> Void)?
    /// Called after the user dismissed or restored a calendar entry: free time, Home and
    /// Claude's copy of the calendar are worked out again.
    @ObservationIgnored public var onEventDismissalsChange: (@MainActor () -> Void)?
    @ObservationIgnored public var onWeatherSettingsChange: (@MainActor () -> Void)?
    /// Called after faith or photo-reminder settings changed: timed reminders are planned again.
    @ObservationIgnored public var onTimedRemindersChange: (@MainActor () -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let cloud: KeyValueMirror?
    @ObservationIgnored private var isApplyingRemote = false

    private static func deviceDefaults() -> UserDefaults {
        let group = StandardIdentifiersData.appGroup
        let suite = UserDefaults(suiteName: group)
        if FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil {
            return suite ?? .standard
        }
        // Sideloaded builds can lack an App Group. Keep any readable preferences from older installs.
        let local = UserDefaults.standard
        for key in Key.allCases where local.object(forKey: key.rawValue) == nil {
            if let data = suite?.data(forKey: key.rawValue) { local.set(data, forKey: key.rawValue) }
        }
        return local
    }

    public init(defaults: UserDefaults? = nil, cloud: KeyValueMirror? = nil) {
        let defaults = defaults ?? Self.deviceDefaults()
        self.defaults = defaults
        self.cloud = cloud
        func load<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
            guard let data = defaults.data(forKey: key.rawValue) else { return nil }
            return try? JSONDecoder().decode(type, from: data)
        }
        displayName = load(String.self, .displayName) ?? ""
        appearance = load(AppearancePreference.self, .appearance) ?? .system
        accent = load(AccentPreset.self, .accent) ?? .champagne
        density = load(LayoutDensity.self, .density) ?? .comfortable
        layoutHistory = load(AppLayoutHistory.self, .layoutHistory) ?? AppLayoutHistory()
        calmMode = load(Bool.self, .calmMode) ?? false
        dashboardLayout = load(DashboardLayout.self, .dashboardLayout) ?? .default
        tabConfiguration = load(TabConfiguration.self, .tabConfiguration) ?? .default
        planner = load(PlannerPreferences.self, .planner) ?? PlannerPreferences()
        planning = load(PlanningProfile.self, .planning) ?? PlanningProfile()
        freeTime = load(FreeTimeProfile.self, .freeTime) ?? FreeTimeProfile()
        morningPlannerShownDay = load(String.self, .morningPlannerShownDay)
        focus = load(FocusConfiguration.self, .focus) ?? FocusConfiguration()
        journalStyle = load(JournalStyle.self, .journalStyle) ?? JournalStyle.migrated(serif: load(Bool.self, .journalSerif) ?? true)
        let storedNotifications = load(NotificationPreferences.self, .notifications) ?? NotificationPreferences()
        notifications = storedNotifications
        featureReminders = load(FeatureReminders.self, .featureReminders) ?? FeatureReminders()
        cleanUpKept = load([String: Date].self, .cleanUpKept) ?? [:]
        journalSchedule = load(JournalSchedule.self, .journalSchedule)
            ?? JournalSchedule.migrated(eveningReminderMinutes: storedNotifications.journalReminderMinutes)
        eveningReflectionShownDay = load(String.self, .eveningReflectionShownDay)
        guideVersionSeen = load(Int.self, .guideVersionSeen) ?? 0
        calendarSubscriptions = load([CalendarSubscription].self, .calendarSubscriptions) ?? []
        mailAccounts = load([MailAccount].self, .mailAccounts) ?? []
        mailDismissed = load([String].self, .mailDismissed) ?? []
        mailSettings = load(MailPreferences.self, .mailSettings) ?? MailPreferences()
        let existing = load(Bool.self, .onboardingCompleted) ?? false
        let syncPreference = load(Bool.self, .iCloudSync)
        // Preserve the previous default on upgraded installations.
        iCloudSync = syncPreference ?? existing
        onboardingCompleted = existing
        claudePermissions = load(ClaudePermissions.self, .claudePermissions) ?? .default
        handlesClaudeRequests = load(Bool.self, .handlesClaudeRequests) ?? false
        claudeRoutine = load(ClaudeRoutine.self, .claudeRoutine) ?? ClaudeRoutine()
        healthConnected = load(Bool.self, .healthConnected) ?? false
        calendarConnected = load(Bool.self, .calendarConnected) ?? false
        journalLockEnabled = load(Bool.self, .journalLockEnabled) ?? false
        showAppleReminders = load(Bool.self, .showAppleReminders) ?? false
        screenTime = load(ScreenTimeSettings.self, .screenTime) ?? ScreenTimeSettings()
        photoOfDayReminder = load(Int?.self, .photoOfDayReminder) ?? nil
        faith = load(FaithSettings.self, .faith) ?? FaithSettings()
        offlineMaps = load([OfflineMapArea].self, .offlineMaps) ?? []
        savedPlaces = load([Place].self, .savedPlaces) ?? []
        mapThemeID = load(String.self, .mapThemeID) ?? "standard"
        transitRoutes = load([TransitRoute].self, .transitRoutes) ?? []
        temperatureUnit = load(TemperatureUnit.self, .temperatureUnit) ?? (Locale.current.measurementSystem == .us ? .fahrenheit : .celsius)
        weatherPlace = load(Place?.self, .weatherPlace) ?? nil
        weatherFollowsLocation = load(Bool.self, .weatherFollowsLocation) ?? false
        standby = load(StandbySettings.self, .standby) ?? StandbySettings()
        eventDismissals = load(EventDismissals.self, .eventDismissals) ?? EventDismissals()
        if syncPreference == nil { store(iCloudSync, .iCloudSync) }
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

    // MARK: Look and layout

    /// The look and layout as one value (what Claude reads and proposes changes to).
    public var layout: AppLayout {
        AppLayout(mode: appearance, accent: accent, density: density, home: dashboardLayout, tabs: tabConfiguration)
    }

    /// Sets every part of the look and layout; parts that stay the same are not written again.
    public func setLayout(_ new: AppLayout) {
        if appearance != new.mode { appearance = new.mode }
        if accent != new.accent { accent = new.accent }
        if density != new.density { density = new.density }
        if dashboardLayout != new.home { dashboardLayout = new.home }
        if tabConfiguration != new.tabs { tabConfiguration = new.tabs }
    }

    /// Applies a change Claude proposed and the user approved, and keeps it for undo.
    @discardableResult
    public func applyLayoutChange(_ new: AppLayout, summary: String, requestedBy: String, now: Date = Date()) -> AppLayoutRevision? {
        let before = layout
        var history = layoutHistory
        guard let revision = history.record(before: before, after: new, summary: summary, requestedBy: requestedBy, date: now) else {
            return nil
        }
        layoutHistory = history
        setLayout(new)
        return revision
    }

    /// Undoes a change Claude made: the parts it set that nobody changed since go back.
    @discardableResult
    public func undoLayoutChange(_ id: UUID, now: Date = Date()) throws -> [AppLayoutField] {
        var history = layoutHistory
        let (restored, fields) = try history.undo(id, current: layout, at: now)
        layoutHistory = history
        setLayout(restored)
        return fields
    }

    public func canUndoLayoutChange(_ id: UUID) -> Bool { layoutHistory.canUndo(id, current: layout) }

    // MARK: Day planning

    /// Changes the planning profile in one step (one write, one sync, one change callback).
    /// Nothing is stored when `change` throws.
    @discardableResult
    public func updatePlanning<T>(_ change: (inout PlanningProfile) throws -> T) rethrows -> T {
        var profile = planning
        let result = try change(&profile)
        if profile != planning { planning = profile }
        return result
    }

    // MARK: Free time

    /// Changes the free-time ratings in one step. Nothing is stored when `change` throws.
    @discardableResult
    public func updateFreeTime<T>(_ change: (inout FreeTimeProfile) throws -> T) rethrows -> T {
        var profile = freeTime
        let result = try change(&profile)
        if profile != freeTime { freeTime = profile }
        return result
    }

    /// Erases every preference (Settings → Delete all data).
    public func reset() {
        for key in Key.allCases { defaults.removeObject(forKey: key.rawValue) }
        displayName = ""
        appearance = .system
        accent = .champagne
        density = .comfortable
        layoutHistory = AppLayoutHistory()
        calmMode = false
        dashboardLayout = .default
        tabConfiguration = .default
        planner = PlannerPreferences()
        planning = PlanningProfile()
        freeTime = FreeTimeProfile()
        morningPlannerShownDay = nil
        focus = FocusConfiguration()
        journalStyle = .classic
        journalSchedule = JournalSchedule()
        eveningReflectionShownDay = nil
        guideVersionSeen = 0
        calendarSubscriptions = []
        mailAccounts = []
        mailDismissed = []
        mailSettings = MailPreferences()
        notifications = NotificationPreferences()
        featureReminders = FeatureReminders()
        onboardingCompleted = false
        claudePermissions = .default
        handlesClaudeRequests = false
        claudeRoutine = ClaudeRoutine()
        healthConnected = false
        calendarConnected = false
        journalLockEnabled = false
        showAppleReminders = false
        screenTime = ScreenTimeSettings()
        photoOfDayReminder = nil
        faith = FaithSettings()
        offlineMaps = []
        savedPlaces = []
        mapThemeID = "standard"
        transitRoutes = []
        temperatureUnit = (Locale.current.measurementSystem == .us ? .fahrenheit : .celsius)
        weatherPlace = nil
        weatherFollowsLocation = false
        standby = StandbySettings()
        eventDismissals = EventDismissals()
    }

    private func layoutDidChange() { onLayoutChange?() }

    private func store<T: Encodable>(_ value: T, _ key: Key) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key.rawValue)
        if iCloudSync, key.isSynced, !isApplyingRemote { cloud?.set(data, forKey: key.rawValue) }
    }

    private func applyRemote(_ keys: [String]) {
        guard iCloudSync, let cloud else { return }
        isApplyingRemote = true
        defer { isApplyingRemote = false }
        let decoder = JSONDecoder()
        for raw in keys {
            guard let key = Key(rawValue: raw), key.isSynced, let data = cloud.data(forKey: raw) else { continue }
            switch key {
            case .displayName: if let v = try? decoder.decode(String.self, from: data) { displayName = v }
            case .appearance: if let v = try? decoder.decode(AppearancePreference.self, from: data) { appearance = v }
            case .accent: if let v = try? decoder.decode(AccentPreset.self, from: data) { accent = v }
            case .density: if let v = try? decoder.decode(LayoutDensity.self, from: data) { density = v }
            case .layoutHistory: if let v = try? decoder.decode(AppLayoutHistory.self, from: data) { layoutHistory = v }
            case .dashboardLayout: if let v = try? decoder.decode(DashboardLayout.self, from: data) { dashboardLayout = v }
            case .tabConfiguration: if let v = try? decoder.decode(TabConfiguration.self, from: data) { tabConfiguration = v }
            case .planner:
                // Hidden calendars are per device (calendar identifiers differ between devices).
                if var v = try? decoder.decode(PlannerPreferences.self, from: data) {
                    v.hiddenCalendarIDs = planner.hiddenCalendarIDs
                    v.defaultAppleCalendarID = planner.defaultAppleCalendarID
                    planner = v
                }
            case .planning: if let v = try? decoder.decode(PlanningProfile.self, from: data) { planning = v }
            case .freeTime: if let v = try? decoder.decode(FreeTimeProfile.self, from: data) { freeTime = v }
            case .morningPlannerShownDay: if let v = try? decoder.decode(String?.self, from: data) { morningPlannerShownDay = v }
            case .focus: if let v = try? decoder.decode(FocusConfiguration.self, from: data) { focus = v }
            case .journalStyle: if let v = try? decoder.decode(JournalStyle.self, from: data) { journalStyle = v }
            case .journalSchedule: if let v = try? decoder.decode(JournalSchedule.self, from: data) { journalSchedule = v }
            case .eveningReflectionShownDay: if let v = try? decoder.decode(String?.self, from: data) { eveningReflectionShownDay = v }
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
