import CoreLocation
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import SwiftUI
import UIKit
import UserNotifications

/// Settings → Connections: everything Life OS can connect to, what each brings and how it
/// stands, in one place. A tap connects, opens the page that manages it, or opens the Settings
/// app where only iOS can change a refusal. Only what this install can use is listed.
struct ConnectionsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    /// Notification permission, read asynchronously; the row appears once it is known.
    @State private var notifications: PermissionStatus?
    /// Bumped after connecting, so permissions iOS reports synchronously are read again.
    @State private var revision = 0
    @State private var working: ConnectionKind?
    @State private var error: String?

    var body: some View {
        let _ = revision
        let overview = makeOverview()
        Form {
            Section {
                InfoRow("Connected", value: overview.summary)
            } footer: {
                Text("Life OS connects only what you choose. Weather and public transport times need no account.")
                    .sectionText()
            }
            ForEach(overview.sections) { section in
                Section {
                    ForEach(section.items) { item in row(item) }
                } header: {
                    Text(section.group.title).sectionText()
                } footer: {
                    if section.group == .health {
                        Text("iOS gives Screen Time totals to apps only with Apple's Family Controls permission, which a self-installed app does not get. You copy the daily total from Settings → Screen Time; Life OS adds the goal, mindful pauses, phone-free times and reminders.")
                            .sectionText()
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Connections")
        .errorAlert($error)
        .task { await reload() }
        .onChange(of: scenePhase) { _, phase in
            // Back from the Settings app: permissions may have changed there.
            if phase == .active { Task { await reload() } }
        }
    }

    @ViewBuilder
    private func row(_ item: ConnectionItem) -> some View {
        switch item.action {
        case .manage:
            NavigationLink {
                page(for: item.kind)
            } label: {
                ConnectionLabel(item: item, trailing: nil)
            }
            .accessibilityIdentifier("connections.\(item.kind.rawValue)")
        case .connect:
            Button {
                Task { await connect(item.kind) }
            } label: {
                ConnectionLabel(item: item, trailing: working == item.kind ? nil : "Connect", busy: working == item.kind)
            }
            .disabled(working != nil)
            .accessibilityIdentifier("connections.\(item.kind.rawValue)")
        case .openSettingsApp:
            Button {
                openSettingsApp(for: item.kind)
            } label: {
                ConnectionLabel(item: item, trailing: "Settings")
            }
            .accessibilityHint("Opens the Settings app")
            .accessibilityIdentifier("connections.\(item.kind.rawValue)")
        case .none:
            ConnectionLabel(item: item, trailing: nil)
        }
    }

    @ViewBuilder
    private func page(for kind: ConnectionKind) -> some View {
        switch kind {
        case .appleCalendar, .appleReminders: PlannerSettingsView()
        case .calendarSubscriptions: CalendarAccountsView()
        case .mail: MailSettingsView()
        case .appleHealth: HealthSettingsView()
        case .screenTime: ScreenTimeView()
        case .notifications: NotificationSettingsView()
        case .iCloud: SyncSettingsView()
        case .claude: ClaudeSettingsView()
        case .location: EmptyView()
        }
    }

    private func makeOverview() -> ConnectionsOverview {
        let preferences = app.preferences
        var items: [ConnectionItem] = [
            ConnectionItem(kind: .appleCalendar,
                           state: .permission(Self.status(app.calendarProvider.access), limited: "Add only")),
            ConnectionItem(kind: .calendarSubscriptions, state: .subscriptions(app.calendarSubscriptions.subscriptions.count)),
            ConnectionItem(kind: .appleReminders,
                           state: .reminders(Self.status(app.appleReminders.remindersAccess), shownInPlanner: preferences.showAppleReminders)),
        ]
        if app.mail.isAvailable {
            let accounts = app.mail.accounts
            let failing = accounts.filter { $0.isEnabled && $0.lastError != nil }.count
            items.append(ConnectionItem(kind: .mail, state: .mail(accounts: accounts.count, failing: failing)))
        }
        if app.health.isAvailable {
            items.append(ConnectionItem(kind: .appleHealth, state: preferences.healthConnected ? .connected(nil) : .notConnected))
        }
        items.append(ConnectionItem(kind: .screenTime, state: .screenTime))
        let location = PlaceServices.shared(app).location
        items.append(ConnectionItem(kind: .location,
                                    state: .permission(Self.status(location.authorization), connected: "While using the app")))
        if let notifications {
            items.append(ConnectionItem(kind: .notifications, state: .permission(notifications)))
        }
        if app.capabilities.iCloud {
            items.append(ConnectionItem(kind: .iCloud, state: .iCloud(on: preferences.iCloudSync)))
        }
        items.append(ConnectionItem(kind: .claude,
                                    state: .claude(Self.link(app.account.status), sharedModules: preferences.claudePermissions.enabledModules.count)))
        return ConnectionsOverview(items: items)
    }

    private func reload() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notifications = Self.status(settings.authorizationStatus)
        revision += 1
    }

    private func connect(_ kind: ConnectionKind) async {
        working = kind
        switch kind {
        case .appleCalendar:
            let access = await app.calendarProvider.requestAccess()
            app.preferences.calendarConnected = access.canRead
            app.refreshSnapshot()
        case .appleReminders:
            var access = app.appleReminders.remindersAccess
            if access == .notDetermined { access = await app.appleReminders.requestRemindersAccess() }
            app.preferences.showAppleReminders = access.canRead
        case .appleHealth:
            do {
                try await app.health.requestAuthorization()
                app.preferences.healthConnected = true
                app.refreshSnapshot()
            } catch {
                self.error = error.localizedDescription
            }
        case .location:
            // The answer arrives through the location provider, which this page observes.
            PlaceServices.shared(app).location.requestPermission()
        case .notifications:
            if await app.reminders.requestAuthorization() { app.preferencesDidChange() }
        case .calendarSubscriptions, .mail, .screenTime, .iCloud, .claude:
            break
        }
        working = nil
        await reload()
    }

    private func openSettingsApp(for kind: ConnectionKind) {
        let address = kind == .notifications ? UIApplication.openNotificationSettingsURLString : UIApplication.openSettingsURLString
        if let url = URL(string: address) { openURL(url) }
    }

    private static func status(_ access: CalendarAccess) -> PermissionStatus {
        switch access {
        case .granted: .granted
        case .writeOnly: .limited
        case .denied: .denied
        case .notDetermined: .notDetermined
        }
    }

    private static func status(_ authorization: CLAuthorizationStatus) -> PermissionStatus {
        switch authorization {
        case .authorizedWhenInUse, .authorizedAlways: .granted
        case .denied, .restricted: .denied
        case .notDetermined: .notDetermined
        @unknown default: .notDetermined
        }
    }

    private static func status(_ authorization: UNAuthorizationStatus) -> PermissionStatus {
        switch authorization {
        case .authorized, .provisional, .ephemeral: .granted
        case .denied: .denied
        case .notDetermined: .notDetermined
        @unknown default: .notDetermined
        }
    }

    private static func link(_ status: AccountService.Status) -> ClaudeLink {
        switch status {
        case .notConfigured: .noServer
        case .signedOut: .signedOut
        case .signedIn: .signedIn
        }
    }
}

/// One connection: its icon, name, what it brings and how it stands, with the action on the
/// trailing side when a tap does something other than open a page.
private struct ConnectionLabel: View {
    let item: ConnectionItem
    let trailing: String?
    var busy = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: StandardSpacing.s) {
            SettingsIcon(symbol: item.kind.symbol, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.kind.title).foregroundStyle(StandardColor.textPrimary)
                Text(item.state.label)
                    .font(StandardFont.caption)
                    .foregroundStyle(stateColor)
                Text(item.kind.detail)
                    .font(StandardFont.caption)
                    .foregroundStyle(StandardColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: StandardSpacing.s)
            if busy {
                ProgressView().accessibilityLabel("Connecting")
            } else if let trailing {
                Text(trailing)
                    .font(StandardFont.callout.weight(.semibold))
                    .foregroundStyle(StandardColor.accent)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The accent like every other settings icon; grey while not connected (the state line
    /// below says how it stands).
    private var tint: Color {
        item.state.isConnected ? StandardColor.accent : StandardColor.textSecondary
    }

    private var stateColor: Color {
        switch item.state {
        case .connected: StandardColor.positive
        case .attention, .offInSettings: StandardColor.warning
        case .notConnected, .manual: StandardColor.textSecondary
        }
    }
}
