import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Settings, grouped so each page holds one topic: Profile · Connections (everything Life OS
/// can connect to) · Personalize (look, Home and tab bar, journal) · Plan and remind (planner
/// and calendars, notifications, Apple Health) ·
/// Claude (access, account) · Privacy and data (iCloud, export and delete) · Help (app guide,
/// hands-on tour, about).
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var showsGuide = false

    var body: some View {
        @Bindable var preferences = app.preferences
        Form {
            Section {
                TextField("Your name", text: $preferences.displayName)
                    .textContentType(.givenName)
            } header: { Text("Profile").sectionText() }

            Section {
                SettingsRow("Connections", symbol: "link", id: "connections") {
                    ConnectionsView()
                }
            } footer: {
                Text("Calendars, mail, Apple Health, Screen Time, Claude and more, in one place.")
                    .sectionText()
            }

            Section {
                SettingsRow("Look", symbol: "paintpalette", value: lookSummary, id: "look") {
                    LookSettingsPage()
                }
                SettingsRow("Home & tab bar", symbol: "square.grid.2x2", id: "layout") {
                    LayoutSettingsView()
                }
                SettingsRow("Journal", symbol: AppModule.journal.symbol,
                            value: preferences.journalStyle.title, id: "journal") {
                    JournalSettingsView()
                }
                SettingsRow("Standby", symbol: "display",
                            value: preferences.weatherPlace?.name, id: "standby") {
                    StandbySettingsView()
                }
                SettingsRow("Faith", symbol: "sun.horizon",
                            value: preferences.faith.faith == .notSaying ? nil : preferences.faith.faith.title, id: "faith") {
                    FaithSettingsView()
                }
            } header: { Text("Personalize").sectionText() }

            Section {
                SettingsRow("Planner & calendars", symbol: AppModule.planner.symbol, id: "planner") {
                    PlannerSettingsView()
                }
                SettingsRow("Mail", symbol: "envelope", value: mailSummary, id: "mail") {
                    MailSettingsView()
                }
                SettingsRow("Notifications", symbol: "bell", id: "notifications") {
                    NotificationSettingsView()
                }
                SettingsRow("Clean up", symbol: "archivebox", value: cleanUpSummary, id: "cleanup") {
                    CleanUpView()
                }
                SettingsRow("Apple Health", symbol: AppModule.health.symbol,
                            value: preferences.healthConnected ? "Connected" : nil, id: "health") {
                    HealthSettingsView()
                }
            } header: { Text("Plan & remind").sectionText() }

            Section {
                SettingsRow("Claude", symbol: "sparkle", value: claudeSummary, id: "claude") {
                    ClaudeSettingsView()
                }
                SettingsRow("Account", symbol: "person.crop.circle", value: accountSummary, id: "account") {
                    AccountSettingsView()
                }
            } header: {
                Text("Claude")
                    .sectionText()
            } footer: {
                Text("You connect your own Claude. It only sees the modules you allow, and Life OS holds no AI key.")
                    .sectionText()
            }

            Section {
                if app.capabilities.iCloud {
                    SettingsRow("iCloud sync", symbol: "icloud",
                                value: preferences.iCloudSync ? "On" : "Off", id: "sync") {
                        SyncSettingsView()
                    }
                }
                SettingsRow("Your data", symbol: "tray.full", id: "data") {
                    DataSettingsView()
                }
            } header: { Text("Privacy & data").sectionText() }

            Section {
                Button { showsGuide = true } label: {
                    Label { Text("App guide").foregroundStyle(StandardColor.textPrimary) } icon: {
                        SettingsIcon(symbol: "questionmark.circle")
                    }
                }
                .accessibilityIdentifier("settings.guide")
                // Back to Home, where the tour shows each gesture on the real screens.
                Button { app.tour.start(tabs: app.preferences.tabConfiguration.primary) } label: {
                    Label { Text("Hands-on tour").foregroundStyle(StandardColor.textPrimary) } icon: {
                        SettingsIcon(symbol: "hand.tap")
                    }
                }
                .accessibilityIdentifier("settings.handsOnTour")
                InfoRow("Version", value: Self.versionString)
            } header: { Text("Help").sectionText() } footer: {
                Text(app.capabilities.iCloud
                     ? "Life OS stores your data on your devices and in your iCloud account. Data reaches Claude only through the access you grant."
                     : "Life OS stores your data on this iPhone. Data reaches Claude only through the access you grant.")
                    .sectionText()
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Settings")
        .fullScreenCover(isPresented: $showsGuide) { AppGuideView(mode: .tour) }
        .onChange(of: app.preferences.displayName) { app.refreshSnapshot() }
    }

    private var lookSummary: String {
        let preferences = app.preferences
        return preferences.appearance.title + " · " + preferences.accent.title
    }

    private var mailSummary: String? {
        let count = app.mail.accounts.count
        return count == 0 ? nil : "\(count) mailbox\(count == 1 ? "" : "es")"
    }

    /// How many items Clean up lists, if any.
    private var cleanUpSummary: String? {
        _ = app.store.changes.revision
        let count = app.cleanUpItems().count
        return count > 0 ? "\(count)" : nil
    }

    private var claudeSummary: String {
        let permissions = app.preferences.claudePermissions
        let count = permissions.enabledModules.count
        let modules = count == 0 ? "No access" : "\(count) module\(count == 1 ? "" : "s")"
        return permissions.externalAccessEnabled ? modules + " · Apps" : modules
    }

    private var accountSummary: String {
        switch app.account.status {
        case .notConfigured: "No server"
        case .signedOut: "Signed out"
        case .signedIn: "Signed in"
        }
    }

    static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(version) (\(build))"
    }
}

/// A Settings row: a tinted icon, the title, an optional summary, and the page it opens.
struct SettingsRow<Destination: View>: View {
    let title: String
    let symbol: String
    let value: String?
    let id: String
    let destination: () -> Destination

    init(_ title: String, symbol: String, value: String? = nil, id: String,
         @ViewBuilder destination: @escaping () -> Destination) {
        self.title = title
        self.symbol = symbol
        self.value = value
        self.id = id
        self.destination = destination
    }

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            Label {
                if let value {
                    InfoRow(title, value: value)
                } else {
                    Text(title)
                }
            } icon: {
                SettingsIcon(symbol: symbol)
            }
        }
        .accessibilityIdentifier("settings.\(id)")
    }
}

/// A settings icon. Every row uses the accent, so no colour seems to mean more than another.
struct SettingsIcon: View {
    let symbol: String
    var tint: Color = StandardColor.accent

    var body: some View {
        Image(systemName: symbol)
            .font(.callout.weight(.medium))
            .foregroundStyle(tint)
            .accessibilityHidden(true)
    }
}

// MARK: Look

/// Settings → Look: appearance, accent and spacing.
struct LookSettingsPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var preferences = app.preferences
        Form {
            // Segments, not menus: a menu was still closing while the whole app changed to
            // light or dark, which showed as a flash.
            Section {
                LabeledSegments("Appearance", selection: $preferences.appearance, options: AppearancePreference.allCases) { $0.title }
                AccentPicker(selection: $preferences.accent)
                LabeledSegments("Spacing", selection: $preferences.density, options: LayoutDensity.allCases) { $0.title }
            } footer: {
                Text("Widgets and the focus Live Activity use the accent too. The journal has its own designs in Settings → Journal.")
                    .sectionText()
            }
            Section {
                DensityPreview()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            } header: {
                Text("Preview").sectionText()
            } footer: {
                Text("Compact fits more on Home and in the planner; Comfortable gives everything more room.").sectionText()
            }
            Section {
                AppIconPicker()
            } header: {
                Text("App icon").sectionText()
            } footer: {
                Text("The icon on the Home Screen. Each one has its own dark and tinted look.").sectionText()
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Look")
    }
}

/// A label above a segmented picker (a segmented picker alone shows no label).
private struct LabeledSegments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    init(_ title: String, selection: Binding<Value>, options: [Value], label: @escaping (Value) -> String) {
        self.title = title
        _selection = selection
        self.options = options
        self.label = label
    }

    var body: some View {
        VStack(alignment: .leading, spacing: StandardSpacing.xs) {
            Text(title).font(StandardFont.body)
            SegmentedPicker(title, selection: $selection, options: options.map { ($0, label($0)) })
        }
        .padding(.vertical, StandardSpacing.xxs)
    }
}

/// Two sample Home cards in the spacing chosen above, so a change shows right away.
private struct DensityPreview: View {
    @Environment(\.standardDensity) private var density

    var body: some View {
        VStack(spacing: density.sectionSpacing) {
            sample(caption: "Next up", text: "Team call at 10:00")
            sample(caption: "Today", text: "3 tasks left")
        }
        .animation(StandardMotion.spring, value: density)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview: two cards in the \(density.title) spacing")
    }

    private func sample(caption: String, text: String) -> some View {
        StandardCard {
            VStack(alignment: .leading, spacing: StandardSpacing.xxs) {
                Text(caption.uppercased()).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                Text(text).font(StandardFont.headline).foregroundStyle(StandardColor.textPrimary)
            }
        }
    }
}

/// The app icons in a grid; a tap sets the Home Screen icon (iOS confirms it with a message).
struct AppIconPicker: View {
    @State private var current = AppIconChoice(iconName: UIApplication.shared.alternateIconName)
    @State private var failure: String?
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 58

    var body: some View {
        if UIApplication.shared.supportsAlternateIcons {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: size + 14), spacing: StandardSpacing.s)], spacing: StandardSpacing.m) {
                ForEach(AppIconChoice.allCases) { choice in
                    Button { select(choice) } label: { tile(choice) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(choice.title) icon")
                        .accessibilityAddTraits(choice == current ? .isSelected : [])
                        .accessibilityIdentifier("look.icon.\(choice.rawValue)")
                }
            }
            .padding(.vertical, StandardSpacing.xs)
            if let failure {
                Text(failure).font(StandardFont.footnote).foregroundStyle(StandardColor.destructive)
            }
        } else {
            Text("This device keeps the standard icon.").foregroundStyle(StandardColor.textSecondary)
        }
    }

    private func tile(_ choice: AppIconChoice) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        return VStack(spacing: StandardSpacing.xs) {
            Image(choice.previewName)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(shape)
                .overlay(shape.strokeBorder(choice == current ? StandardColor.accent : StandardColor.separator,
                                            lineWidth: choice == current ? 2.5 : 1))
                .overlay(alignment: .bottomTrailing) {
                    if choice == current {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.body)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, StandardColor.accent)
                            .offset(x: 6, y: 6)
                            .accessibilityHidden(true)
                    }
                }
            Text(choice.title)
                .font(StandardFont.caption)
                .foregroundStyle(choice == current ? StandardColor.textPrimary : StandardColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private func select(_ choice: AppIconChoice) {
        guard choice != current else { return }
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(choice.iconName)
                current = choice
                failure = nil
            } catch {
                failure = "The icon could not be changed: \(error.localizedDescription)"
            }
        }
    }
}

// MARK: Home and tab bar

/// Settings → Home & tab bar: the three tab-bar modules, Home cards and Claude's changes.
struct LayoutSettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var preferences = app.preferences
        Form {
            Section {
                Toggle("Calm mode", isOn: $preferences.calmMode)
                    .accessibilityIdentifier("settings.calmMode")
            } footer: {
                Text("Show only the next appointment, up to three tasks and today’s habits on Home. Turn it off to return to your saved layout.").sectionText()
            }
            Section {
                NavigationLink("Tab bar") { TabBarSettingsView() }
                NavigationLink("Home cards") { DashboardArrangeList() }
                if !preferences.layoutHistory.isEmpty {
                    NavigationLink {
                        LayoutHistoryView()
                    } label: {
                        InfoRow("Changes by Claude", value: "\(preferences.layoutHistory.revisions.count)")
                    }
                }
            } footer: {
                Text("On Home, touch and hold a card to move, resize or remove it, and add widgets with +. With “Look and layout” allowed, Claude can suggest a new look, Home cards or tab bar. Nothing changes until you approve it, and each change can be undone.")
                    .sectionText()
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Home & tab bar")
    }
}

// MARK: Sync

struct SyncSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var cloudStatus: CloudAccountStatus?
    @State private var syncSettingAtLaunch: Bool?

    var body: some View {
        @Bindable var preferences = app.preferences
        Form {
            Section {
                InfoRow("iCloud", value: cloudStatus?.title ?? "Checking…")
                InfoRow("Storage", value: storageTitle)
                Toggle("Sync with iCloud", isOn: $preferences.iCloudSync)
                if let initial = syncSettingAtLaunch, initial != preferences.iCloudSync {
                    Text("Restart Life OS to apply this change.")
                        .font(StandardFont.footnote)
                        .foregroundStyle(StandardColor.warning)
                }
            } footer: {
                Text("Your data syncs through your private iCloud database. Nothing is lost when sync is off: it stays on this device. Settings like the look and the journal design sync too.")
                    .sectionText()
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("iCloud sync")
        .task {
            if Self.launchSetting == nil { Self.launchSetting = app.preferences.iCloudSync }
            syncSettingAtLaunch = Self.launchSetting
            cloudStatus = await CloudAccountStatus.current()
        }
    }

    /// The setting when this page first opened in this run, so the restart note survives leaving the page.
    @MainActor static var launchSetting: Bool?

    private var storageTitle: String {
        switch app.store.storageMode {
        case .iCloud: "iCloud"
        case .local: "This device"
        case .inMemory: "Temporary"
        }
    }
}

// MARK: Your data

struct DataSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var error: String?
    @State private var exportDocument: JSONExportDocument?
    @State private var showExporter = false
    @State private var confirmDeleteAll = false

    var body: some View {
        Form {
            Section {
                Button("Export data") { export() }
            } footer: {
                Text("The export is a JSON file of everything Life OS stores. Apple Calendar events and Health data stay in those apps and are not included.")
                    .sectionText()
            }
            Section {
                Button("Delete all data", role: .destructive) { confirmDeleteAll = true }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Your data")
        .fileExporter(isPresented: $showExporter, document: exportDocument, contentType: .json,
                      defaultFilename: "Life OS-export-\(Self.fileDate.string(from: Date()))") { result in
            if case .failure(let failure) = result { error = failure.localizedDescription }
            exportDocument = nil
        }
        .confirmationDialog("Delete all Life OS data?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) {
                perform($error) { try app.deleteAllLocalData() }
            }
        } message: {
            Text(app.store.storageMode == .iCloud
                 ? "Tasks, journal, habits, goals and every other record are removed from this device and from your other devices through iCloud. This cannot be undone. Export your data first if you want a copy."
                 : "Tasks, journal, habits, goals and every other record are removed from this device. This cannot be undone. Export your data first if you want a copy.")
        }
        .errorAlert($error)
    }

    private func export() {
        Task {
            // The export contains the journal: with the journal lock on, confirm the owner first.
            guard await app.journalLock.confirmAccess(reason: "Export your data, including your journal") else {
                if let message = app.journalLock.lastError { error = message }
                return
            }
            perform($error) {
                exportDocument = JSONExportDocument(data: try app.exportData())
                showExporter = true
            }
        }
    }

    private static let fileDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

struct JSONExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

// MARK: Tab bar

struct TabBarSettingsView: View {
    @Environment(AppModel.self) private var app

    private static let choices = TabBarModules.all

    var body: some View {
        let primary = app.preferences.tabConfiguration.primary
        Form {
            Section {
                ForEach(Array(primary.enumerated()), id: \.offset) { index, module in
                    Picker("Tab \(index + 2)", selection: Binding(get: { module }, set: { choose($0, at: index) })) {
                        ForEach(Self.choices) { choice in
                            Label(choice.title, systemImage: choice.symbol).tag(choice)
                        }
                    }
                }
            } footer: {
                Text("Home is always the first tab and More the last. Everything else is in More.")
                    .sectionText()
            }
            Section {
                Button("Restore default") { app.preferences.tabConfiguration = .default }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Tab bar")
    }

    /// Puts `module` in slot `index`; if it already has another slot, the two swap.
    private func choose(_ module: AppModule, at index: Int) {
        var primary = app.preferences.tabConfiguration.primary
        guard primary.indices.contains(index) else { return }
        if let existing = primary.firstIndex(of: module) {
            primary.swapAt(existing, index)
        } else {
            primary[index] = module
        }
        app.preferences.tabConfiguration = TabConfiguration(primary: primary)
    }
}

// MARK: Planner and calendars

struct PlannerSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var access: CalendarAccess = .notDetermined
    @State private var remindersAccess: CalendarAccess = .notDetermined
    @State private var calendars: [CalendarInfo] = []

    var body: some View {
        @Bindable var preferences = app.preferences
        Form {
            Section {
                NavigationLink("Day planner") { DayPlannerSettingsView() }
            } footer: {
                Text("The morning planner, what calendar entries mean, and the ideas Life OS suggests for free time.")
                    .sectionText()
            }

            Section {
                MinutesTimePicker(title: "Day starts", minutes: $preferences.planner.dayStartMinutes)
                MinutesTimePicker(title: "Day ends", minutes: $preferences.planner.dayEndMinutes)
                if preferences.planner.dayEndMinutes <= preferences.planner.dayStartMinutes {
                    Text("The end of the day must be after its start.")
                        .font(StandardFont.footnote)
                        .foregroundStyle(StandardColor.warning)
                }
            } header: {
                Text("Working hours")
                    .sectionText()
            } footer: {
                Text("Plan my day fills free time inside these hours.")
                    .sectionText()
            }

            Section {
                Stepper("Unestimated tasks: \(preferences.planner.settings.defaultEstimateMinutes) min",
                        value: $preferences.planner.settings.defaultEstimateMinutes, in: 5...240, step: 5)
                Stepper("Break after each block: \(preferences.planner.settings.breakMinutes) min",
                        value: $preferences.planner.settings.breakMinutes, in: 0...60, step: 5)
                Stepper("Longest block: \(preferences.planner.settings.maxBlockMinutes) min",
                        value: $preferences.planner.settings.maxBlockMinutes, in: 15...240, step: 15)
            } header: { Text("Plan my day").sectionText() }

            Section {
                calendarAccessRow
                NavigationLink {
                    CalendarAccountsView()
                } label: {
                    InfoRow("Accounts & subscriptions", value: subscriptionSummary)
                }
                .accessibilityIdentifier("settings.calendarAccounts")
            } header: {
                Text("Calendars")
                    .sectionText()
            } footer: {
                Text("Google, Outlook, Exchange, Yahoo, iCloud and CalDAV accounts come in through Apple Calendar; other calendars can be subscribed to by link. Life OS shows your Apple Calendar events next to its own. It changes an Apple Calendar event only when you save it in Life OS, or approve a change Claude proposes.")
                    .sectionText()
            }

            Section {
                Toggle("Show in planner", isOn: Binding(get: { preferences.showAppleReminders }, set: setShowReminders))
                if preferences.showAppleReminders || remindersAccess == .denied {
                    switch remindersAccess {
                    case .denied, .writeOnly:
                        Text("Allow access in the Settings app → Privacy & Security → Reminders → Life OS.")
                            .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                    default:
                        EmptyView()
                    }
                }
            } header: {
                Text("Apple Reminders")
                    .sectionText()
            } footer: {
                Text("Open reminders due on a day appear above its timeline, overdue ones on today. Life OS only reads them; it never changes or deletes them.")
                    .sectionText()
            }

            if access.canRead, !calendars.isEmpty {
                CalendarChoiceSections(calendars: calendars)
                Section {
                    NavigationLink("Entries that don't concern you") { DismissedEventsSettingsView() }
                }
                let writable = calendars.filter(\.allowsModifications)
                if !writable.isEmpty {
                    Section {
                        Picker("New Apple events go to", selection: $preferences.planner.defaultAppleCalendarID) {
                            Text("System default").tag(String?.none)
                            ForEach(writable) { calendar in Text(calendar.title).tag(Optional(calendar.id)) }
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Planner")
        .onAppear(perform: reload)
        .onChange(of: app.preferences.planner) { app.preferencesDidChange() }
    }

    private var subscriptionSummary: String {
        let count = app.calendarSubscriptions.subscriptions.count
        return count == 0 ? "" : "\(count) subscription\(count == 1 ? "" : "s")"
    }

    @ViewBuilder private var calendarAccessRow: some View {
        switch access {
        case .granted:
            InfoRow("Access", value: "Full access")
        case .writeOnly:
            InfoRow("Access", value: "Add only")
            Text("Life OS can add events but not read them. Allow full access in the Settings app → Privacy & Security → Calendars.")
                .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
        case .denied:
            InfoRow("Access", value: "Not allowed")
            Text("Allow access in the Settings app → Privacy & Security → Calendars → Life OS.")
                .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
        case .notDetermined:
            Button("Connect Apple Calendar") {
                Task {
                    access = await app.calendarProvider.requestAccess()
                    app.preferences.calendarConnected = access.canRead
                    reload()
                    app.refreshSnapshot()
                }
            }
        }
    }

    private func reload() {
        access = app.calendarProvider.access
        remindersAccess = app.appleReminders.remindersAccess
        calendars = access.canRead ? app.calendarProvider.calendars() : []
    }

    /// Turning reminders on asks for Reminders access the first time; without access the
    /// setting stays off.
    private func setShowReminders(_ show: Bool) {
        guard show else {
            app.preferences.showAppleReminders = false
            return
        }
        Task {
            var current = app.appleReminders.remindersAccess
            if current == .notDetermined { current = await app.appleReminders.requestRemindersAccess() }
            remindersAccess = current
            app.preferences.showAppleReminders = current.canRead
        }
    }

    private func visibility(of calendar: CalendarInfo) -> Binding<Bool> {
        Binding {
            !app.preferences.planner.hiddenCalendarIDs.contains(calendar.id)
        } set: { visible in
            if visible {
                app.preferences.planner.hiddenCalendarIDs.remove(calendar.id)
            } else {
                app.preferences.planner.hiddenCalendarIDs.insert(calendar.id)
            }
            app.refreshSnapshot()
        }
    }
}

// MARK: Notifications

struct NotificationSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var authorized: Bool?

    var body: some View {
        @Bindable var preferences = app.preferences
        Form {
            if authorized == false {
                Section {
                    Text("Notifications are turned off for Life OS. Turn them on in the Settings app → Notifications → Life OS.")
                        .font(StandardFont.footnote)
                        .foregroundStyle(StandardColor.warning)
                }
            }
            Section {
                Toggle("Task reminders", isOn: $preferences.notifications.taskReminders)
                Toggle("Habit reminders", isOn: $preferences.notifications.habitReminders)
                Toggle("Focus phase alerts", isOn: $preferences.notifications.focusPhaseAlerts)
            } footer: {
                Text("Reminders use the times you set on each task, habit and event.")
                    .sectionText()
            }
            Section {
                routineRow("Morning planning", minutes: $preferences.notifications.morningPlanMinutes, defaultMinutes: 8 * 60)
                NavigationLink {
                    JournalSettingsView()
                } label: {
                    InfoRow("Journal", value: preferences.journalSchedule.reminders ? preferences.journalSchedule.summary : "Off")
                }
            } header: { Text("Daily routines").sectionText() }
            Section {
                MorningBriefingControls()
                BedtimeReminderControls(showPlanSettings: false)
                NavigationLink("Bedtime helper") { BedtimeSettingsView() }
                Toggle("Monthly clean-up", isOn: $preferences.featureReminders.monthlyCleanUp)
            } header: { Text("More reminders").sectionText() }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Notifications")
        .task { authorized = await app.reminders.requestAuthorization() }
        .onChange(of: app.preferences.notifications) { app.preferencesDidChange() }
    }

    @ViewBuilder
    private func routineRow(_ title: String, minutes: Binding<Int?>, defaultMinutes: Int) -> some View {
        Toggle(title, isOn: Binding(get: { minutes.wrappedValue != nil },
                                    set: { minutes.wrappedValue = $0 ? defaultMinutes : nil }))
        if minutes.wrappedValue != nil {
            MinutesTimePicker(title: "Time", minutes: Binding(get: { minutes.wrappedValue ?? defaultMinutes },
                                                             set: { minutes.wrappedValue = $0 }))
        }
    }
}

// MARK: Health

struct HealthSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                if !app.health.isAvailable {
                    Text("Apple Health is not available on this device.")
                        .foregroundStyle(StandardColor.textSecondary)
                } else if app.preferences.healthConnected {
                    InfoRow("Status", value: "Connected")
                    Text("To change what Life OS may read, open the Health app → your profile → Apps → Life OS.")
                        .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                } else {
                    Button("Connect Apple Health") {
                        Task {
                            do {
                                try await app.health.requestAuthorization()
                                app.preferences.healthConnected = true
                                app.refreshSnapshot()
                            } catch {
                                self.error = error.localizedDescription
                            }
                        }
                    }
                }
            } footer: {
                Text("Life OS reads sleep, activity, heart rate and workouts to show them in Health, Home and Insights. It never writes to Health and does not store Health data. Claude sees Health data only if you allow it separately in Settings → Claude.")
                    .sectionText()
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Apple Health")
        .errorAlert($error)
    }
}

// MARK: Account

struct AccountSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmDelete = false
    @State private var confirmSignOut = false

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    ServerSettingsView()
                } label: {
                    if let serverName {
                        InfoRow("Server", value: serverName)
                    } else {
                        Text("Connect a server")
                    }
                }
                .accessibilityIdentifier("account.server")
            } header: {
                Text("Server")
                    .sectionText()
            } footer: {
                if app.account.status == .notConfigured {
                    Text("Claude reaches your data through your own Life OS server, for example one deployed free on Vercel. Everything except Claude works without one.")
                        .sectionText()
                }
            }

            switch app.account.status {
            case .notConfigured:
                EmptyView()
            case .signedOut:
                Section {
                    AccountSignInView()
                        .listRowBackground(Color.clear)
                } footer: {
                    Text("An account is needed only for Claude. Life OS stores your tasks, journal and other data in iCloud, not on the server.")
                        .sectionText()
                }
            case .signedIn(let userID):
                Section {
                    InfoRow(signedInTitle, value: String(userID.prefix(8)))
                    if app.account.signInMethod == .accountKey {
                        NavigationLink("Account key") { AccountKeyView() }
                    }
                    Button("Sign out") { confirmSignOut = true }
                } footer: {
                    Text(signOutFooter)
                        .sectionText()
                }
                Section {
                    Button("Delete server account", role: .destructive) { confirmDelete = true }
                        .disabled(app.account.isWorking)
                } footer: {
                    Text("Deletes your conversations, the data shared with Claude, connected Claude apps and the server's activity log. Your data on this device and in iCloud stays.")
                        .sectionText()
                }
            }
            if let message = app.account.lastError {
                Section {
                    Text(message).font(StandardFont.footnote).foregroundStyle(StandardColor.warning)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Account")
        .accountKeyReveal(app)
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                Task {
                    await app.account.signOut()
                }
            }
        }
        .confirmationDialog("Delete your Life OS server account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete account", role: .destructive) {
                Task {
                    if await app.account.deleteServerAccount() {
                        app.preferences.claudePermissions.externalAccessEnabled = false
                    }
                }
            }
        } message: {
            Text("Connected Claude apps lose access immediately. This cannot be undone.")
        }
    }

    /// The server's host (and port, if it has one).
    private var serverName: String? {
        guard let url = app.account.serverURL, let host = url.host else { return nil }
        return url.port.map { "\(host):\($0)" } ?? host
    }

    private var signedInTitle: String {
        switch app.account.signInMethod {
        case .apple: "Signed in with Apple"
        case .accountKey: "Signed in with account key"
        case .development: "Developer sign-in"
        case nil: "Signed in"
        }
    }

    private var signOutFooter: String {
        let base = "Signing out stops this device from syncing with Claude. Connected Claude apps can still read what was shared until you disconnect them in Claude → Claude apps."
        return app.account.signInMethod == .accountKey ? base + " Signing in again needs the account key." : base
    }
}

/// Signs in to the current server in the ways it offers: an account key (setting a personal
/// server up on this device, or creating an account on a shared one), Sign in with Apple, and in
/// debug builds a development sign-in for a local server.
struct AccountSignInView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @State private var message: String?
    @State private var key = ""
    @State private var showsKeyEntry = false

    var body: some View {
        VStack(spacing: StandardSpacing.s) {
            if let options = app.account.options {
                methods(options)
            } else if let error = app.account.optionsError {
                Text(error)
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.warning)
                    .multilineTextAlignment(.center)
                Button("Try again") { Task { await app.account.loadOptions() } }
                    .buttonStyle(SecondaryButtonStyle())
            } else {
                ProgressView()
            }

            if app.account.isWorking {
                ProgressView()
            }
            if let text = message ?? app.account.lastError {
                Text(text)
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.warning)
                    .multilineTextAlignment(.center)
            }
        }
        .task { await app.account.loadOptions() }
    }

    @ViewBuilder private func methods(_ options: ServerOptions) -> some View {
        if let owner = options.owner {
            if owner.isOpen {
                // Shared server: anyone with the app can create an account. A key saved on this
                // device (or typed in) signs in to an existing one instead.
                if app.account.savedAccountKey == nil {
                    Text("Create an account on this Life OS server to use Claude. Only what you allow for Claude leaves this device, and the server stores it encrypted.")
                        .font(StandardFont.footnote)
                        .foregroundStyle(StandardColor.textSecondary)
                        .multilineTextAlignment(.center)
                    Button("Create account", action: createAccount)
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(app.account.isWorking)
                } else {
                    savedKeySignIn
                    Button("Create a new account", action: createAccount)
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(app.account.isWorking)
                }
                if showsKeyEntry {
                    keyEntry(hint: "Enter the account key of your account.")
                } else {
                    Button("I have an account key") { showsKeyEntry = true }
                        .font(StandardFont.footnote)
                        .buttonStyle(.borderless)
                }
            } else if owner.claimed {
                savedKeySignIn
                keyEntry(hint: "Enter the account key you saved when this server was set up.")
            } else {
                Text("This server has no owner yet. Set it up here: this device signs in, and you get an account key to sign in on your other devices.")
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.textSecondary)
                    .multilineTextAlignment(.center)
                Button("Set up this server") {
                    message = nil
                    Task { await app.account.setUpServer() }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(app.account.isWorking)
            }
        }

        if options.apple && app.capabilities.signInWithApple {
            AppleSignInButton(colorScheme: colorScheme) { result in
                switch result {
                case .success(let token):
                    message = nil
                    Task { await app.account.signIn(identityToken: token) }
                case .failure(let failure):
                    message = failure.message
                case .cancelled:
                    break
                }
            }
            .frame(height: 48)
            .disabled(app.account.isWorking)
        }

        #if DEBUG
        if options.dev {
            Button("Developer sign-in (local server)") {
                Task { await app.account.devSignIn(installationID: DevInstallation.id) }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(app.account.isWorking)
        }
        #endif

        if options.owner == nil && !(options.apple && app.capabilities.signInWithApple) && !Self.offersDevSignIn(options) {
            Text("This server offers no sign-in that this version of Life OS supports.")
                .font(StandardFont.footnote)
                .foregroundStyle(StandardColor.textSecondary)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder private var savedKeySignIn: some View {
        if let saved = app.account.savedAccountKey {
            Button("Sign in with saved account key") {
                message = nil
                Task { await app.account.signIn(accountKey: saved) }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(app.account.isWorking)
        }
    }

    @ViewBuilder private func keyEntry(hint: String) -> some View {
        TextField("Account key", text: $key, prompt: Text("XXXXX-XXXXX-XXXXX-XXXXX-XXXXX"))
            .font(.system(.body, design: .monospaced))
            .textFieldStyle(.roundedBorder)
            .textContentType(.password)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .submitLabel(.go)
            .onSubmit(signInWithKey)
        Button("Sign in with account key", action: signInWithKey)
            .buttonStyle(SecondaryButtonStyle())
            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || app.account.isWorking)
        Text(hint)
            .font(StandardFont.footnote)
            .foregroundStyle(StandardColor.textSecondary)
            .multilineTextAlignment(.center)
    }

    private func createAccount() {
        message = nil
        Task { await app.account.createAccount() }
    }

    /// The development sign-in exists only in debug builds.
    private static func offersDevSignIn(_ options: ServerOptions) -> Bool {
        #if DEBUG
        return options.dev
        #else
        return false
        #endif
    }

    private func signInWithKey() {
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        message = nil
        let entered = key
        Task {
            await app.account.signIn(accountKey: entered)
            if app.account.isSignedIn { key = "" }
        }
    }
}

#if DEBUG
/// A random id per installation for the development sign-in.
enum DevInstallation {
    static var id: String {
        let key = "standard.dev-installation-id"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }
}
#endif

/// Settings → Journal: the journal lock.
struct JournalLockSection: View {
    @Environment(AppModel.self) private var app
    @State private var error: String?

    var body: some View {
        let lock = app.journalLock
        let availability = lock.availability()
        Section {
            Toggle(isOn: Binding(get: { lock.isEnabled }, set: { enabled in
                Task {
                    if !(await lock.setEnabled(enabled)), let message = lock.lastError { error = message }
                }
            })) {
                Label("Lock Journal", systemImage: "lock")
            }
            .disabled(lock.isAuthenticating || (!availability.isAvailable && !lock.isEnabled))
        } header: {
            Text("Privacy")
                .sectionText()
        } footer: {
            Group {
                switch availability {
                case .unavailable(let reason):
                    Text(reason)
                default:
                    Text("The journal opens with \(availability.methodName) and locks again when you leave Life OS. Exporting your data asks too. What Claude may read is set separately in Claude settings.")
                }
            }
            .sectionText()
        }
        .errorAlert($error)
    }
}
