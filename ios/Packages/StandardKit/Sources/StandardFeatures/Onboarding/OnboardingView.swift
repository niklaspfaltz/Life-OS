import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import SwiftUI

/// First launch: the app guide with the name first and the privacy promise last.
struct OnboardingView: View {
    var body: some View { AppGuideView(mode: .firstRun) }
}

/// The app guide (`AppGuide`): one page per chapter, explaining every feature, with the
/// choices that belong there right on the page (look, journal rhythm and design, the
/// morning day planner, connections). First launch shows it full screen with a name page and
/// Skip; Settings → Help → App guide and Home's "What's new" show it as a tour. Nothing is
/// requested from the system until the user taps the button for it.
struct AppGuideView: View {
    enum Mode { case firstRun, tour }

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let mode: Mode
    /// The hands-on tour follows the last page (Start or Done; not Skip or Close). Always after
    /// the first launch; from "What's new" too.
    var startsHandsOnTour = false
    @State private var step = 0
    @State private var name = ""
    @FocusState private var nameFocused: Bool
    @State private var calendarAccess: CalendarAccess?
    @State private var choosingCalendars = false
    @State private var connectingMail = false
    @State private var healthRequested = false
    @State private var notificationsAllowed: Bool?
    @State private var cloudStatus: CloudAccountStatus?

    private enum Page: Hashable {
        case welcome
        /// What the user's days should be about (sport, productivity, calm …).
        case focus
        case chapter(AppGuide.Chapter)
        case privacy
    }

    private var pages: [Page] {
        let chapters = AppGuide.chapters.map(Page.chapter)
        // The focus comes first in the tour too, so people who started before it existed see it.
        return mode == .firstRun ? [.welcome, .focus] + chapters + [.privacy] : [.focus] + chapters
    }

    var body: some View {
        let pages = pages
        let last = pages.count - 1
        VStack(spacing: 0) {
            if mode == .tour {
                HStack {
                    Spacer()
                    Button("Close") { finish() }
                        .frame(minHeight: 44)
                        .padding(.horizontal, StandardSpacing.screenMargin)
                }
            }
            TabView(selection: $step) {
                ForEach(pages.indices, id: \.self) { index in
                    page(pages[index]).tag(index)
                }
            }
            // The system's page dots sit on top of the page and covered its last lines; these sit
            // below it instead.
            .tabViewStyle(.page(indexDisplayMode: .never))

            VStack(spacing: StandardSpacing.s) {
                PageDots(count: pages.count, current: step)
                Button(step == last ? (mode == .firstRun ? "Start" : "Done") : "Continue") { advance(last: last) }
                    .buttonStyle(PrimaryButtonStyle())
                    // The dots are too small to touch; VoiceOver hears the page here instead.
                    .accessibilityValue("Page \(step + 1) of \(pages.count)")
                if mode == .firstRun && step < last {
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
        // Moving on, by button or by swiping, puts the keyboard away.
        .onChange(of: step) { _, _ in nameFocused = false }
        .sheet(isPresented: $choosingCalendars) {
            NavigationStack { CalendarChoiceView(showsDone: true) }
        }
        .sheet(isPresented: $connectingMail) {
            NavigationStack {
                MailSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { connectingMail = false } }
                    }
            }
        }
        .task {
            name = app.preferences.displayName
            if app.capabilities.iCloud { cloudStatus = await CloudAccountStatus.current() }
        }
    }

    @ViewBuilder
    private func page(_ page: Page) -> some View {
        switch page {
        case .welcome: welcome
        case .focus: focusPage
        case .chapter(let chapter): chapterPage(chapter)
        case .privacy: privacy
        }
    }

    private var focusPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StandardSpacing.l) {
                VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                    Image(systemName: "scope")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(StandardColor.accent)
                        .accessibilityHidden(true)
                    Text("What matters to you?").font(StandardFont.title).foregroundStyle(StandardColor.textPrimary)
                    Text("Pick up to three. Ideas for your free time come from them first, and Home starts with the cards that fit.")
                        .font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                }
                LifeFocusGrid()
                Text("Later: Settings → Planner → Day planner")
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.textTertiary)
            }
            .padding(StandardSpacing.screenMargin)
            .padding(.top, StandardSpacing.xl)
        }
    }

    private var welcome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StandardSpacing.l) {
                Text("Life OS")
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
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onSubmit {
                            nameFocused = false
                            saveName()
                        }
                }
                Text("The next pages show what Life OS can do. Pick a look and how you like to journal on the way, or skip and do it later in Settings.")
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.textSecondary)
            }
            .padding(StandardSpacing.screenMargin)
            .padding(.top, StandardSpacing.xxl)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private func chapterPage(_ chapter: AppGuide.Chapter) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StandardSpacing.l) {
                VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                    Image(systemName: chapter.symbol)
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(StandardColor.accent)
                        .accessibilityHidden(true)
                    Text(chapter.title).font(StandardFont.title).foregroundStyle(StandardColor.textPrimary)
                    Text(chapter.summary).font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                }
                if let choice = chapter.choice { choiceView(choice) }
                VStack(alignment: .leading, spacing: StandardSpacing.m) {
                    ForEach(chapter.features, id: \.self) { feature in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(feature.title).font(StandardFont.headline).foregroundStyle(StandardColor.textPrimary)
                            Text(feature.detail).font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Text("Later: \(chapter.settingsPath)")
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.textTertiary)
            }
            .padding(StandardSpacing.screenMargin)
            .padding(.top, StandardSpacing.xl)
        }
    }

    @ViewBuilder
    private func choiceView(_ choice: AppGuide.Choice) -> some View {
        @Bindable var preferences = app.preferences
        switch choice {
        case .look:
            StandardCard {
                VStack(alignment: .leading, spacing: StandardSpacing.s) {
                    SegmentedPicker("Appearance", selection: $preferences.appearance,
                                    options: AppearancePreference.allCases.map { ($0, $0.title) })
                    AccentPicker(selection: $preferences.accent)
                    SegmentedPicker("Spacing", selection: $preferences.density,
                                    options: LayoutDensity.allCases.map { ($0, $0.title) })
                }
            }
        case .journal:
            StandardCard {
                VStack(alignment: .leading, spacing: StandardSpacing.s) {
                    Text("When do you like to write?").font(StandardFont.headline)
                    FlowLayout {
                        ForEach(JournalSchedule.Moments.allCases) { moments in
                            FilterChip(moments.title, selected: preferences.journalSchedule.moments == moments) {
                                preferences.journalSchedule.moments = moments
                            }
                        }
                    }
                    Text("Design").font(StandardFont.headline)
                    JournalStylePicker(selection: $preferences.journalStyle)
                }
            }
        case .dayPlanner:
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                ConnectionRow(symbol: "calendar", title: "Apple Calendar",
                              detail: "Google, Outlook, Exchange and other accounts you added in iOS Settings come along. Life OS changes events only when you save a change.",
                              state: calendarState) {
                    Task {
                        let access = await app.calendarProvider.requestAccess()
                        calendarAccess = access
                        app.preferences.calendarConnected = access.canRead
                    }
                }
                if (calendarAccess ?? app.calendarProvider.access).canRead {
                    Button {
                        choosingCalendars = true
                    } label: {
                        Label("Choose which calendars to use", systemImage: "checklist")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("onboarding.chooseCalendars")
                }
                StandardCard {
                    Toggle("Open the day planner in the morning", isOn: Binding(
                        get: { app.preferences.planning.morningPlanner },
                        set: { value in app.preferences.updatePlanning { $0.morningPlanner = value } }))
                }
            }
        case .connections:
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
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
                              detail: "Reminders for tasks, habits, focus sessions and your journal times.",
                              state: notificationState) {
                    Task { notificationsAllowed = await app.reminders.requestAuthorization() }
                }
                if app.mail.isAvailable {
                    ConnectionRow(symbol: "envelope", title: "Mail",
                                  detail: "See who waits for your reply, answer in Life OS, and get time for it in your day plan. Claude sees mail only if you allow it.",
                                  state: app.mail.hasAccounts ? .done("Connected") : .available) {
                        connectingMail = true
                    }
                }
                if app.weather.canFollowLocation {
                    ConnectionRow(symbol: "location", title: "Weather where you are",
                                  detail: "Home and standby always show the weather where you are. Only your position, rounded to about a kilometre, goes to the free weather service Open-Meteo.",
                                  state: weatherState, actionTitle: "Turn on") {
                        Task { await app.weather.followLocation() }
                    }
                }
            }
        case .claude:
            StandardCard {
                Text("Connect Claude when you are ready in Settings → Claude. It starts with no access until you choose modules.")
                    .font(StandardFont.callout)
                    .foregroundStyle(StandardColor.textSecondary)
            }
        }
    }

    private var privacy: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StandardSpacing.l) {
                Text("Private by design")
                    .font(StandardFont.title)
                    .foregroundStyle(StandardColor.textPrimary)
                PrivacyPoint(symbol: "icloud", text: cloudText)
                PrivacyPoint(symbol: "sparkle", text: "Life OS has no AI of its own. You can connect your own Claude later in Settings → Claude, and it only sees the modules you allow. Journal and Health stay private unless you turn them on.")
                PrivacyPoint(symbol: "hand.raised", text: "Claude never deletes anything without your approval, and every action is logged in Settings → Claude.")
                PrivacyPoint(symbol: "questionmark.circle", text: "You can open this guide again any time in Settings → Help.")
            }
            .padding(StandardSpacing.screenMargin)
            .padding(.top, StandardSpacing.xl)
        }
    }

    private var cloudText: String {
        guard app.capabilities.iCloud else { return "Your data is stored on this iPhone." }
        return switch cloudStatus {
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

    private var weatherState: ConnectionRow.Status {
        let weather = app.weather
        if weather.locationDenied { return .done("Not allowed") }
        if weather.isLocating { return .done("Finding you…") }
        return weather.followsLocation ? .done("On") : .available
    }

    private var notificationState: ConnectionRow.Status {
        switch notificationsAllowed {
        case true?: .done("Allowed")
        case false?: .done("Not allowed")
        case nil: .available
        }
    }

    private func advance(last: Int) {
        nameFocused = false
        if step == 0, mode == .firstRun { saveName() }
        if step < last {
            withAnimation { step += 1 }
        } else {
            finish(startingTour: mode == .firstRun || startsHandsOnTour)
        }
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { app.preferences.displayName = trimmed }
    }

    private func finish(startingTour: Bool = false) {
        app.preferences.guideVersionSeen = AppGuide.version
        switch mode {
        case .firstRun:
            saveName()
            app.preferences.onboardingCompleted = true
            app.preferencesDidChange()
        case .tour:
            app.preferencesDidChange()
            dismiss()
        }
        if startingTour { app.tour.start(tabs: app.preferences.tabConfiguration.primary) }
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
    var actionTitle = "Connect"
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
                    Button(actionTitle, action: connect)
                        .buttonStyle(SecondaryButtonStyle())
                case .done(let label):
                    Text(label).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                }
            }
        }
    }
}

/// Where the guide is: one dot per page, the current one in the accent colour. Only drawn: the
/// Continue button tells VoiceOver the page, and swiping moves between pages.
private struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(index == current ? StandardColor.accent : StandardColor.separator)
                    .frame(width: index == current ? 8 : 6, height: index == current ? 8 : 6)
            }
        }
        .frame(minHeight: 12)
        .animation(StandardMotion.spring, value: current)
        .accessibilityHidden(true)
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
