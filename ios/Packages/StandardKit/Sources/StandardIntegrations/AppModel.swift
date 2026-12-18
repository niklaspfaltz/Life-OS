import Foundation
import Observation
import StandardCore
import StandardData
import StandardShared

/// Composition root: owns the store, preferences and services and connects the side effects
/// of every data change (widget snapshot, reminders, Claude mirror). Apple-framework
/// services are passed in by the app target; previews pass the stand-ins.
@MainActor
@Observable
public final class AppModel {
    public let store: DataStore
    public let preferences: PreferencesStore
    public let backend: BackendClient
    public let account: AccountService
    public let bridge: BridgeSyncService
    public let focus: FocusController
    /// Apple Calendar plus subscribed calendars (`SubscribedCalendarProvider`).
    public let calendarProvider: CalendarProviding
    public let calendarSubscriptions: CalendarSubscriptionStore
    private let combinedCalendar: SubscribedCalendarProvider
    /// Mailboxes read for "Waiting for your reply", and mail written and sent from Life OS
    /// (device only; Claude sees waiting mail only where the user lets it read Mail).
    public let mail: MailStore
    public let weather: WeatherStore
    public let transit: TransitStore
    /// Where STANDARD keeps its files (feeds, mail state, weather, offline maps).
    public let stateDirectory: URL
    public let appleReminders: AppleRemindersProviding
    public let health: HealthProviding
    public let reminders: ReminderScheduling
    public let widgets: WidgetReloading
    public let externalData: ExternalDataLoader
    public let runner: ClaudeToolRunner
    public let shared: SharedStore
    public let journalLock: JournalLock
    /// The hands-on tour on the real screens (after the first-run guide, or Settings → Help).
    public let tour = TourController()
    /// What this install may use; features it cannot are hidden (AppCapabilities).
    public let capabilities = AppCapabilities.from(
        provisioningProfile: Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision").flatMap { try? Data(contentsOf: $0) })

    /// A link to open (widgets, notifications, App Intents); RootView consumes it.
    public var pendingDeepLink: DeepLink?
    /// Set when the bundled tool catalog cannot be loaded; every Claude tool is then denied.
    public private(set) var catalogError: String?
    /// Today's Apple Calendar events and recent sleep, refreshed with the widget snapshot.
    public private(set) var todayAppleEvents: [AgendaEvent] = []
    public private(set) var recentSleep: [SleepNight]?
    /// Bumped when Apple Calendar or Reminders changed outside STANDARD, so screens that show
    /// them reload.
    public private(set) var externalChangeCount = 0
    /// Today and tomorrow as the day planner sees them: entries, free time and suggestions.
    public private(set) var dayOutlook: [DayOutlook] = []
    /// The first daily snapshot is still loading.
    public private(set) var isLoadingDay = true
    /// The day planner opens on the first eligible morning visit.
    public var showsDayPlanner = false
    /// UI tests turn the morning planner off: a sheet that depends on the time of day would make them flaky.
    @ObservationIgnored public var opensMorningPlanner = true
    /// The evening reflection is open (it opens by itself after the evening journal time).
    public var showsEveningReflection = false
    /// UI tests turn this off for the same reason as the morning planner.
    @ObservationIgnored public var opensEveningReflection = true
    /// Standby is on screen (above everything else). What would open by itself waits until it closes.
    public var isStandbyShowing = false

    @ObservationIgnored private var snapshotTask: Task<Void, Never>?
    @ObservationIgnored private var started = false

    public init(store: DataStore, preferences: PreferencesStore, secrets: SecretStore, calendarProvider: CalendarProviding,
                health: HealthProviding, reminders: ReminderScheduling, widgets: WidgetReloading,
                liveActivity: FocusActivityPresenting, appleReminders: AppleRemindersProviding? = nil,
                authenticator: DeviceAuthenticating? = nil, attester: AppAttesting? = nil,
                mailReader: MailboxReading? = nil, mailSender: MailSending? = nil, oauthAuthorizer: OAuthAuthorizing? = nil,
                oauthConfigurations: [OAuthConfiguration] = [], weatherLocator: WeatherLocating? = nil,
                shared: SharedStore = .shared, stateDirectory: URL) {
        self.store = store
        self.preferences = preferences
        let subscriptions = CalendarSubscriptionStore(preferences: preferences, secrets: secrets,
                                                      directory: stateDirectory.appending(path: "CalendarSubscriptions"))
        calendarSubscriptions = subscriptions
        weather = WeatherStore(preferences: preferences, directory: stateDirectory.appending(path: "Weather"), locator: weatherLocator)
        transit = TransitStore(preferences: preferences)
        self.stateDirectory = stateDirectory
        let mail = MailStore(preferences: preferences, secrets: secrets, directory: stateDirectory.appending(path: "Mail"),
                             reader: mailReader, sender: mailSender, authorizer: oauthAuthorizer, oauth: oauthConfigurations)
        self.mail = mail
        let calendarProvider = SubscribedCalendarProvider(base: calendarProvider, subscriptions: subscriptions)
        calendarProvider.dismissals = { [unowned preferences] in preferences.eventDismissals }
        self.calendarProvider = calendarProvider
        combinedCalendar = calendarProvider
        self.appleReminders = appleReminders ?? NoAppleReminders()
        self.health = health
        self.reminders = reminders
        self.widgets = widgets
        self.shared = shared
        journalLock = JournalLock(authenticator: authenticator ?? UnavailableAuthenticator(), preferences: preferences)
        let backend = BackendClient(secrets: secrets, attester: attester)
        self.backend = backend
        account = AccountService(backend: backend)

        let catalog: ToolCatalog
        do {
            catalog = try ToolCatalog.bundled()
        } catch {
            catalog = ToolCatalog(version: 0, modules: [], entityModules: [:], tools: [])
            catalogError = "Claude's tool list could not be loaded, so Claude cannot access any data."
        }
        let external = ExternalDataLoader(calendar: calendarProvider, health: health, preferences: preferences)
        externalData = external
        // Mail goes to Claude only with Mail allowed under Settings → Claude (the exporter checks).
        external.mail = { [unowned mail] in mail.share }
        let applier = ToolWriteApplier(store: store, calendarProvider: calendarProvider, preferences: preferences, mail: mail)
        let runner = ClaudeToolRunner(store: store, preferences: preferences, applier: applier, catalog: catalog)
        self.runner = runner
        bridge = BridgeSyncService(backend: backend, runner: runner, store: store, preferences: preferences, external: external,
                                   reminders: reminders, stateDirectory: stateDirectory)
        focus = FocusController(store: store, shared: shared, reminders: reminders, activity: liveActivity, widgets: widgets,
                                preferences: preferences)
        account.onAccountChange = { [weak self] serverChanged in
            guard let self else { return }
            // Data goes to a new server only after the user allows Claude apps there.
            if serverChanged { self.preferences.claudePermissions.externalAccessEnabled = false }
            self.bridge.resetForNewAccount()
            Task {
                await self.bridge.sync(full: true)
                await self.bridge.refreshStatus()
            }
        }
        subscriptions.onChange = { [weak self] in self?.externalCalendarDidChange() }
        preferences.onLayoutChange = { [weak self] in self?.layoutDidChange() }
        preferences.onPlanningChange = { [weak self] in self?.planningDidChange() }
        preferences.onFreeTimeChange = { [weak self] in self?.bridge.markDirty() }
        preferences.onEventDismissalsChange = { [weak self] in self?.externalCalendarDidChange() }
        preferences.onWeatherSettingsChange = { [weak self] in
            self?.weather.settingsDidChange()
            self?.rescheduleReminders()
        }
        weather.onReport = { [weak self] in
            self?.refreshDayOutlook()
            if self?.preferences.featureReminders.daily.morningBriefing == true { self?.rescheduleReminders() }
        }
        // Mail checked, set aside, a draft or a mailbox changed: the day planner's "Answer your mail"
        // and, with Mail allowed, Claude's copy.
        mail.onChange = { [weak self] in
            self?.refreshDayOutlook()
            self?.bridge.markDirty()
        }
        preferences.onTimedRemindersChange = { [weak self] in self?.rescheduleReminders() }
    }

    // MARK: Entries that do not concern the user

    /// Leaves a calendar entry out of the planner, Home, widgets and Claude (it stays in the
    /// calendar). Old dismissed occurrences are forgotten on the way.
    public func dismissEvent(_ event: AgendaEvent, wholeSeries: Bool = false) {
        var dismissals = preferences.eventDismissals.pruned(endedBefore: Date().addingTimeInterval(-30 * 86_400))
        dismissals.dismiss(event, wholeSeries: wholeSeries)
        preferences.eventDismissals = dismissals
    }

    public func restoreEvent(_ event: AgendaEvent) {
        var dismissals = preferences.eventDismissals
        dismissals.restore(event)
        preferences.eventDismissals = dismissals
    }

    /// Dismissed entries in `range`, so a screen can offer to bring them back.
    public func dismissedEvents(in range: DateInterval) -> [AgendaEvent] {
        combinedCalendar.dismissedEvents(in: range)
    }

    /// Runs once after launch.
    public func start() {
        guard !started else { return }
        started = true
        store.prepare()
        store.changes.addObserver { [weak self] domains in
            self?.dataDidChange(domains)
        }
        applyWidgetActions()
        focus.reload()
        rescheduleReminders()
        // A new widget can show local tasks and habits even while external data is loading.
        if shared.loadSnapshot().generatedAt == WidgetSnapshot.empty.generatedAt {
            shared.saveSnapshot(store.snapshots.build(displayName: preferences.displayName, appleEvents: [],
                sleepNights: nil, focus: focus.state, accent: preferences.accent, now: Date()))
            widgets.reloadAll()
        }
        refreshSnapshot(immediately: true)
        Task { await bridge.sync(full: true) }
    }

    /// The scene became active: apply what widgets queued and catch up on external requests.
    public func becameActive() {
        applyWidgetActions()
        focus.reload()
        openMorningPlannerIfDue()
        openEveningReflectionIfDue()
        refreshSnapshot(immediately: isLoadingDay)
        account.refresh()
        // Calendar accounts fetch what changed while the app was away (only if their copy is old).
        calendarProvider.refreshSources()
        Task { await calendarSubscriptions.refreshStale() }
        Task { await mail.checkIfNeeded() }
        Task { await weather.refresh() }
        if !transit.routes.isEmpty {
            Task {
                let events = upcomingEvents(hours: 7 * 24)
                for route in transit.routes where route.timing != .now {
                    await transit.refresh(route, events: events)
                }
            }
        }
        // Prayer times move a little every day, so their reminders are re-planned on each open.
        if preferences.faith.remindersOn || replansFeatureRemindersOnOpen { rescheduleReminders() }
        Task {
            await bridge.sync()
            await bridge.refreshStatus()
        }
    }

    /// Background app refresh (usually early in the morning): Claude's copy of the day, the
    /// calendar and the rest is brought up to date before the user opens the app, and the
    /// widgets show the new day.
    public func backgroundRefresh() async {
        start()
        await writeSnapshot()
        if dailyAlertsEnabled { rescheduleReminders() }
        await bridge.syncAfterPush()
    }

    /// A background push said Claude commands are waiting (the app may have been launched for it).
    public func handleCommandsPush() async {
        start()
        await bridge.syncAfterPush()
    }

    public func enteredBackground() {
        journalLock.lock()
        refreshSnapshot(immediately: true)
        Task { await bridge.sync() }
    }

    /// Apple Calendar or Reminders changed outside STANDARD: refresh Home, widgets, open
    /// screens and the Claude mirror.
    public func externalCalendarDidChange() {
        externalChangeCount &+= 1
        if dailyAlertsEnabled { rescheduleReminders() }
        refreshSnapshot()
        bridge.markDirty()
    }

    /// Pull to refresh (Home, the planner). The calendar accounts are asked for what changed on
    /// their servers, subscribed calendars are downloaded again, and Home's entries are read
    /// again before the spinner goes away (before, the refresh only queued a rebuild and ended
    /// at once, and nothing asked the accounts to sync). Weather and mail come along on Home.
    public func refreshCalendars() async {
        calendarProvider.refreshSources()
        await calendarSubscriptions.refreshAll()
        externalChangeCount &+= 1
        if dailyAlertsEnabled { rescheduleReminders() }
        bridge.markDirty()
        snapshotTask?.cancel()
        await writeSnapshot()
    }

    /// Everything Home shows from outside the app: calendars, weather and mail.
    public func refreshHome() async {
        async let weatherDone: Void = weather.refresh(force: true)
        async let mailDone: Void = mail.checkIfNeeded()
        await refreshCalendars()
        _ = await (weatherDone, mailDone)
    }

    public func open(_ url: URL) {
        if let link = DeepLink(url: url) { pendingDeepLink = link }
    }

    /// Standby closed. The day planner or evening reflection that waited opens now, unless
    /// standby closed for a link or something else is still open underneath (`openDue` false).
    public func standbyDidClose(openDue: Bool) {
        isStandbyShowing = false
        guard openDue else { return }
        openMorningPlannerIfDue()
        openEveningReflectionIfDue()
    }

    /// Notification and calendar preferences changed (hidden calendars change what Claude sees too).
    public func preferencesDidChange() {
        rescheduleReminders()
        refreshSnapshot()
        bridge.markDirty()
    }

    // MARK: Day planner

    /// Works out today's and tomorrow's outlook again from the data at hand (Apple Calendar is
    /// not read again here; that happens with the widget snapshot).
    public func refreshDayOutlook(now: Date = Date()) {
        dayOutlook = store.exporter.dayOutlook(from: now, days: 2, appleEvents: todayAppleEvents, profile: preferences.planning,
                                               suggestionDays: 2, weather: ideaWeather, mail: mailReplies, now: now)
    }

    /// Mail that waits for a reply, for the day planner on this device. The copy shared with
    /// Claude is built elsewhere and never has it.
    private var mailReplies: MailReplies? {
        mail.hasAccounts ? MailReplies(mail.waiting) : nil
    }

    /// The forecast as the day planner uses it (nil without weather).
    private var ideaWeather: IdeaWeather? {
        weather.report.map { IdeaWeather(report: $0, calendar: store.planner.calendar) }
    }

    /// Opens the day planner the first time the app becomes active in the morning (from 4:00
    /// until the time set in Settings → Planner), once per day across the user's devices.
    public func openMorningPlannerIfDue(now: Date = Date()) {
        let profile = preferences.planning
        guard opensMorningPlanner, profile.morningPlanner, preferences.onboardingCompleted, pendingDeepLink == nil,
              !isStandbyShowing, !tour.isActive else { return }
        let calendar = store.planner.calendar
        let minutes = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let day = DayMath.dayKey(now, calendar: calendar)
        guard minutes >= 4 * 60, minutes < profile.morningPlannerUntil, preferences.morningPlannerShownDay != day else { return }
        refreshDayOutlook(now: now)
        showsDayPlanner = true
    }

    // MARK: Journal

    /// Opens the evening reflection the first time the app becomes active after the evening
    /// journal time, once per day across devices, unless today already has an evening entry.
    public func openEveningReflectionIfDue(now: Date = Date()) {
        guard opensEveningReflection, preferences.onboardingCompleted, pendingDeepLink == nil, !showsDayPlanner,
              !isStandbyShowing, !tour.isActive else { return }
        let calendar = store.journal.calendar
        let times = store.journal.entries(on: now).map(\.createdAt)
        var schedule = preferences.journalSchedule
        let bedtime = preferences.screenTime.bedtimeMinutes
        if preferences.screenTime.methods.contains(.bedtime), bedtime >= 17 * 60 {
            schedule.eveningMinutes = min(schedule.eveningMinutes, bedtime - 30)
        }
        guard schedule.eveningReflectionIsDue(now: now, shownDay: preferences.eveningReflectionShownDay,
                                              entryTimesToday: times, calendar: calendar) else { return }
        showsEveningReflection = true
    }

    public func recoverTodayTravel(now: Date = Date()) async {
        let calendar = store.planner.calendar
        guard !transit.routes.isEmpty else { return }
        await transit.recoverToday(events: upcomingEvents(hours: 1, now: now), now: now, calendar: calendar)
    }

    public func eveningReview(for day: Date = Date()) -> EveningReview {
        store.exporter.eveningReview(day: day, appleEvents: todayAppleEvents, profile: preferences.planning)
    }

    /// The device also takes sleep and planned journeys into account. The Free time
    /// export omits these intervals and screen time.
    public func freeTimeOverview(for day: Date = Date()) -> FreeTimeDayOverview {
        let calendar = store.exporter.calendar
        let range = DayMath.dayInterval(containing: day, calendar: calendar)
        let external = calendarProvider.events(in: range)
        return store.exporter.freeTimeOverview(day: day, appleEvents: external, profile: preferences.planning,
                                               screenTimeMinutes: preferences.screenTime.minutes(on: day, calendar: calendar),
                                               sleep: recentSleep?.flatMap { $0.asleepIntervals ?? [] } ?? [],
                                               travel: transit.plannedTravel(events: store.planner.occurrences(in: range) + external))
    }

    /// Saves the reflection as the day's evening entry and the free time with how long it took,
    /// then ticks off what the user did: planned tasks are completed, habits checked, and ideas
    /// they did come up more often.
    /// - Parameter freeTimePrefilled: keys of the free time already logged when the reflection
    ///   opened; it is not counted again for the ideas.
    @discardableResult
    public func saveEveningReflection(_ review: EveningReview, _ answers: EveningReviewAnswers, freeTimePrefilled: Set<String> = [],
                                      now: Date = Date()) throws -> JournalEntry {
        let entry = try store.saveEveningReflection(review, answers, freeTimePrefilled: freeTimePrefilled, now: now)
        var fresh = answers
        fresh.freeTime.removeAll { freeTimePrefilled.contains(FreeTimeLog.key($0)) }
        let ideas = EveningReviewComposer.ideasDone(fresh, profile: preferences.planning)
        if !ideas.isEmpty { preferences.updatePlanning { profile in ideas.forEach { profile.notePlanned($0) } } }
        return entry
    }

    /// Adds a suggestion to the day's plan; ideas planned often come up more often.
    public func plan(_ suggestion: DaySuggestion) throws {
        try store.planner.addBlock(DayOutlookBuilder.block(for: suggestion), on: suggestion.interval.start)
        if suggestion.kind == .activity { preferences.updatePlanning { $0.notePlanned(suggestion.refID) } }
        refreshDayOutlook()
    }

    /// The suggestion went into the calendar (the user saved it in the event editor): ideas count
    /// as planned, and the day is read again so it is not suggested twice.
    public func addedToCalendar(_ suggestion: DaySuggestion) {
        if suggestion.kind == .activity { preferences.updatePlanning { $0.notePlanned(suggestion.refID) } }
        refreshDayOutlook()
    }

    /// Hides a suggestion for the rest of its day.
    public func skipForToday(_ suggestion: DaySuggestion) {
        let day = DayMath.dayKey(suggestion.interval.start, calendar: store.planner.calendar)
        preferences.updatePlanning { $0.skip(suggestion.id, on: day) }
    }

    /// Never suggests this idea again (Settings → Planner can bring it back).
    public func markNotInterested(_ suggestion: DaySuggestion) {
        guard suggestion.canMarkNotInterested else { return }
        preferences.updatePlanning { $0.markNotInterested(suggestion.refID) }
    }

    /// The planning profile changed (here, by Claude or on another device).
    private func planningDidChange() {
        if dailyAlertsEnabled { rescheduleReminders() }
        refreshDayOutlook()
        bridge.markDirty()
    }

    /// The look and layout changed (in Settings, by an approved Claude change, an undo, or on
    /// another device): widgets take the accent, and Claude sees the new layout.
    private func layoutDidChange() {
        refreshSnapshot()
        bridge.markDirty()
    }

    /// Rebuilds the widget snapshot (debounced) and reloads widget timelines.
    public func refreshSnapshot(immediately: Bool = false) {
        snapshotTask?.cancel()
        snapshotTask = Task { [weak self] in
            if !immediately { try? await Task.sleep(nanoseconds: 800_000_000) }
            guard !Task.isCancelled, let self else { return }
            await self.writeSnapshot()
        }
    }

    /// Every record STANDARD stores, as JSON (Settings → Export data). Apple Calendar and
    /// Health data are not included: they belong to those apps.
    public func exportData() throws -> Data {
        let records = store.exporter.records(for: Set(AIModule.allCases).subtracting([.health]), external: .none, includeHealth: false)
        struct Export: Encodable {
            var exportedAt: Date
            var app = "Life OS"
            var formatVersion = 1
            var records: [BridgeRecord]
        }
        let encoder = BridgeJSON.encoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Export(exportedAt: Date(), records: records))
    }

    /// Erases all STANDARD data on this device (and, with iCloud sync, on the user's other
    /// devices), the widget data and the preferences. The server account is separate.
    public func deleteAllLocalData() throws {
        if focus.isActive { focus.stop() }
        try store.deleteAllData()
        shared.saveSnapshot(.empty)
        shared.saveFocusState(nil)
        _ = shared.drainActions()
        calendarSubscriptions.removeAll()
        mail.removeAll()
        transit.clearHistory()
        try? FileManager.default.removeItem(at: stateDirectory.appending(path: "OfflineMaps"))
        preferences.reset()
        widgets.reloadAll()
    }

    /// Own events and calendar entries from now for `hours`, for trips tied to entries.
    public func upcomingEvents(hours: Double = 24, now: Date = Date()) -> [AgendaEvent] {
        let range = DateInterval(start: Calendar.current.startOfDay(for: now), end: now.addingTimeInterval(hours * 3600))
        return CalendarGrid.deduplicate(store.planner.occurrences(in: range) + calendarProvider.events(in: range))
    }

    // MARK: Private

    private func dataDidChange(_ domains: Set<DataDomain>) {
        if domains.contains(.tasks) || domains.contains(.habits) || domains.contains(.events)
            || (domains.contains(.journal) && preferences.photoOfDayReminder != nil)
            || featureRemindersDepend(on: domains) { rescheduleReminders() }
        if !domains.subtracting([.claude, .profile]).isEmpty { refreshSnapshot() }
        if domains.contains(where: { $0.aiModule != nil }) { bridge.markDirty() }
    }

    /// Applies what widgets and App Intents queued in the App Group (also called directly by
    /// intents that run in the app's process).
    public func applyWidgetActions() {
        let focusActions = IntentActionProcessor(store: store, shared: shared).drain()
        if !focusActions.isEmpty { focus.apply(focusActions) }
    }

    var dailyAlertsEnabled: Bool {
        let daily = preferences.featureReminders.daily
        return daily.morningBriefing || daily.bedtimeReminder
    }

    private func rescheduleReminders() {
        reminders.reschedule(tasks: store.tasks.openTasks(), habits: store.habits.habits(), events: upcomingEventReminders(),
                             preferences: preferences.notifications, journal: preferences.journalSchedule,
                             timed: prayerReminders() + photoReminders() + screenTimeReminders() + featureTimedReminders(),
                             calendar: store.tasks.calendar)
    }

    // MARK: Faith

    /// The place prayer times are worked out for: the one set for faith, else the weather place.
    public var prayerPlace: Place? { preferences.faith.place ?? preferences.weatherPlace }

    /// Prayer reminders for the next three days (re-planned whenever the app opens).
    func prayerReminders(now: Date = Date()) -> [TimedReminder] {
        let faith = preferences.faith
        return faith.reminders(from: now, days: 3, place: prayerPlace, calendar: store.tasks.calendar).map { item in
            TimedReminder(id: "prayer." + item.id, date: item.time, title: item.slot.name,
                          body: faith.intention.isEmpty ? "A moment for \(faith.faith.practiceWord.lowercased())." : faith.intention,
                          link: .prayer)
        }
    }

    /// The photo-of-the-day reminder for the next three days, skipping days that have a photo.
    func photoReminders(now: Date = Date()) -> [TimedReminder] {
        guard let minutes = preferences.photoOfDayReminder else { return [] }
        let calendar = store.journal.calendar
        return (0..<3).compactMap { offset -> TimedReminder? in
            let day = DayMath.addDays(offset, to: calendar.startOfDay(for: now), calendar: calendar)
            let fire = DayMath.date(on: day, minutesSinceMidnight: minutes, calendar: calendar)
            guard fire > now, offset > 0 || store.journal.photoOfTheDay(day) == nil else { return nil }
            return TimedReminder(id: "photo." + DayMath.dayKey(day, calendar: calendar), date: fire, title: "Photo of the day",
                                 body: "One picture of today for your journal.", link: .photoOfDay)
        }
    }

    // MARK: Screen time

    func screenTimeReminders(now: Date = Date()) -> [TimedReminder] {
        preferences.screenTime.reminders(from: now, days: 3, calendar: store.tasks.calendar).map {
            TimedReminder(id: "screen." + $0.id, date: $0.date, title: $0.title, body: $0.body, link: .module(.screenTime))
        }
    }

    /// What the "Mindful Pause" shortcut action opens: the pause, or (right after the user chose
    /// to continue) the app itself again, so the automation does not loop.
    /// Apps without a known link get the pause screen, which then only says to switch back.
    public func mindfulPauseTarget(appName: String, now: Date = Date()) -> URL? {
        let name = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let pause = DeepLink.mindfulPause(app: name).url
        if preferences.screenTime.shouldPause(name, now: now) { return pause }
        return preferences.screenTime.pausedApp(named: name)?.urlScheme.flatMap(URL.init(string:)) ?? pause
    }

    public func recordPause(appName: String, continued: Bool, now: Date = Date()) {
        preferences.screenTime.recordPause(appName, continued: continued, at: now, calendar: store.tasks.calendar)
    }

    /// Marks today's prayer as done (or not) for the streak.
    public func setPrayedToday(_ prayed: Bool, now: Date = Date()) {
        let key = DayMath.dayKey(now, calendar: store.tasks.calendar)
        // Only the last year is kept.
        let cutoff = DayMath.dayKey(now.addingTimeInterval(-366 * 86_400), calendar: store.tasks.calendar)
        var days = preferences.faith.prayedDays.filter { $0 >= cutoff }
        if prayed { days.insert(key) } else { days.remove(key) }
        preferences.faith.prayedDays = days
    }

    /// Occurrences in the next 8 days of STANDARD events that have a reminder.
    func upcomingEventReminders(now: Date = Date()) -> [EventReminder] {
        let calendar = store.planner.calendar
        let window = DateInterval(start: now, end: now.addingTimeInterval(8 * 86_400))
        var result: [EventReminder] = []
        for event in store.planner.allEvents() {
            guard let minutes = event.reminderMinutes else { continue }
            for occurrence in event.occurrences(in: window, calendar: calendar) where occurrence.start > now || occurrence.isAllDay {
                result.append(EventReminder(eventID: event.id, title: occurrence.title, start: occurrence.start,
                                            isAllDay: occurrence.isAllDay, minutesBefore: minutes))
            }
        }
        return result
    }

    private func writeSnapshot() async {
        let now = Date()
        let calendar = store.tasks.calendar
        let today = calendar.startOfDay(for: now)
        let window = DateInterval(start: today, end: DayMath.addDays(2, to: today, calendar: calendar))
        // Health stays on the device here: the snapshot is only read by STANDARD's widgets.
        let data = await externalData.load(eventWindow: window, includeHealth: true, healthDays: 8)
        guard !Task.isCancelled else { return }
        isLoadingDay = false
        todayAppleEvents = data.appleEvents
        recentSleep = data.sleepNights
        refreshDayOutlook(now: now)
        let snapshot = store.snapshots.build(displayName: preferences.displayName, appleEvents: data.appleEvents,
                                             sleepNights: data.sleepNights, focus: focus.state, accent: preferences.accent, now: now)
        shared.saveSnapshot(snapshot)
        widgets.reloadAll()
    }
}
