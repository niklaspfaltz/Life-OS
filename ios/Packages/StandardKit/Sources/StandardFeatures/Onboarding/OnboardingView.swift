import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import SwiftUI

/// First launch: name, then optional connections. Every step can be skipped; nothing is
/// requested from the system until the user taps the button for it.
struct OnboardingView: View {
    @Environment(AppModel.self) private var app
    @State private var step = 0
    @State private var name = ""
    @State private var calendarAccess: CalendarAccess?
    @State private var healthRequested = false
    @State private var notificationsAllowed: Bool?
    @State private var cloudStatus: CloudAccountStatus?

    private let lastStep = 2

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $step) {
                welcome.tag(0)
                connections.tag(1)
                privacy.tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            VStack(spacing: StandardSpacing.s) {
                Button(step == lastStep ? "Start" : "Continue") { advance() }
                    .buttonStyle(PrimaryButtonStyle())
                if step < lastStep {
                    Button { finish() } label: {
                        Text("Skip")
                            .font(StandardFont.callout)
                            .foregroundStyle(StandardColor.textSecondary)
                            .frame(minWidth: 88, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(StandardSpacing.screenMargin)
        }
        .standardScreen()
        .task {
            name = app.preferences.displayName
            cloudStatus = await CloudAccountStatus.current()
        }
    }

    private var welcome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StandardSpacing.l) {
                Text("STANDARD")
                    .font(StandardFont.display)
                    .tracking(4)
                    .foregroundStyle(StandardColor.textPrimary)
                Text("Your day, tasks, habits, journal and goals in one calm place.")
                    .font(StandardFont.title)
                    .foregroundStyle(StandardColor.textPrimary)
                VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                    Text("What should we call you?")
                        .font(StandardFont.callout)
                        .foregroundStyle(StandardColor.textSecondary)
                    TextField("Name", text: $name)
                        .textContentType(.givenName)
                        .font(StandardFont.headline)
                        .padding(StandardSpacing.m)
                        .background(StandardColor.surface, in: RoundedRectangle(cornerRadius: StandardRadius.medium))
                        .submitLabel(.continue)
                        .onSubmit { advance() }
                }
            }
            .padding(StandardSpacing.screenMargin)
            .padding(.top, StandardSpacing.xxl)
        }
    }

    private var connections: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StandardSpacing.l) {
                Text("Connect what you use")
                    .font(StandardFont.title)
                    .foregroundStyle(StandardColor.textPrimary)
                Text("All optional. You can change each of these later in Settings.")
                    .font(StandardFont.callout)
                    .foregroundStyle(StandardColor.textSecondary)

                ConnectionRow(symbol: "calendar", title: "Apple Calendar",
                              detail: "See your events next to your plan. STANDARD changes them only when you save a change.",
                              state: calendarState) {
                    Task {
                        let access = await app.calendarProvider.requestAccess()
                        calendarAccess = access
                        app.preferences.calendarConnected = access.canRead
                    }
                }

                if app.health.isAvailable {
                    ConnectionRow(symbol: "heart", title: "Apple Health",
                                  detail: "Sleep, activity and workouts in Health and Insights. Read only, never stored.",
                                  state: healthRequested ? .done("Connected") : .available) {
                        Task {
                            do {
                                try await app.health.requestAuthorization()
                                app.preferences.healthConnected = true
                                healthRequested = true
                            } catch {
                                healthRequested = false
                            }
                        }
                    }
                }

                ConnectionRow(symbol: "bell", title: "Notifications",
                              detail: "Reminders for tasks, habits and focus sessions you set.",
                              state: notificationState) {
                    Task { notificationsAllowed = await app.reminders.requestAuthorization() }
                }
            }
            .padding(StandardSpacing.screenMargin)
            .padding(.top, StandardSpacing.xl)
        }
    }

    private var privacy: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StandardSpacing.l) {
                Text("Private by design")
                    .font(StandardFont.title)
                    .foregroundStyle(StandardColor.textPrimary)
                PrivacyPoint(symbol: "icloud", text: cloudText)
                PrivacyPoint(symbol: "sparkle", text: "STANDARD has no AI of its own. You can connect your own Claude later in Settings → Claude, and it only sees the modules you allow. Journal and Health stay private unless you turn them on.")
                PrivacyPoint(symbol: "hand.raised", text: "Claude never deletes anything without your approval, and every action is logged in Settings → Claude.")
            }
            .padding(StandardSpacing.screenMargin)
            .padding(.top, StandardSpacing.xl)
        }
    }

    private var cloudText: String {
        switch cloudStatus {
        case .available:
            "Your data is stored on this device and synced through your private iCloud account."
        case .none:
            "Your data is stored on this device and, when iCloud is available, synced through your private iCloud account."
        default:
            "iCloud is not available right now, so your data stays on this device. Sign in to iCloud to sync it to your other devices."
        }
    }

    private var calendarState: ConnectionRow.Status {
        switch calendarAccess ?? app.calendarProvider.access {
        case .granted: .done("Connected")
        case .writeOnly: .done("Add only")
        case .denied: .done("Not allowed")
        case .notDetermined: .available
        }
    }

    private var notificationState: ConnectionRow.Status {
        switch notificationsAllowed {
        case true?: .done("Allowed")
        case false?: .done("Not allowed")
        case nil: .available
        }
    }

    private func advance() {
        if step == 0 { saveName() }
        if step < lastStep {
            withAnimation { step += 1 }
        } else {
            finish()
        }
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { app.preferences.displayName = trimmed }
    }

    private func finish() {
        saveName()
        app.preferences.onboardingCompleted = true
        app.preferencesDidChange()
    }
}

private struct ConnectionRow: View {
    enum Status: Equatable {
        case available
        case done(String)
    }

    let symbol: String
    let title: String
    let detail: String
    let state: Status
    let connect: () -> Void

    var body: some View {
        StandardCard {
            HStack(alignment: .top, spacing: StandardSpacing.m) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(StandardColor.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                    Text(title).font(StandardFont.headline).foregroundStyle(StandardColor.textPrimary)
                    Text(detail).font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                }
                Spacer(minLength: StandardSpacing.s)
                switch state {
                case .available:
                    Button("Connect", action: connect)
                        .buttonStyle(SecondaryButtonStyle())
                case .done(let label):
                    Text(label).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                }
            }
        }
    }
}

private struct PrivacyPoint: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: StandardSpacing.m) {
            Image(systemName: symbol)
                .foregroundStyle(StandardColor.accent)
                .frame(width: 28)
            Text(text)
                .font(StandardFont.body)
                .foregroundStyle(StandardColor.textPrimary)
        }
    }
}
