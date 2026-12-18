import Combine
import SwiftUI
import UIKit
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import StandardShared

enum RootTab: Hashable {
    case home
    case module(AppModule)
    case more

    /// The same place for the hands-on tour.
    var tourScreen: TourScreen {
        switch self {
        case .home: .home
        case .module(let module): .module(module)
        case .more: .more
        }
    }
}

/// Sheets opened from deep links (widgets, notifications, App Intents).
enum RootSheet: Identifiable, Equatable {
    case newTask
    case task(UUID)
    case newJournalEntry
    case claudeRequests
    case claudeConnect(String)
    case dayPlanner
    case journal(JournalMoment)
    case prayer
    case photoOfDay
    case mindfulPause(String)
    case cleanUp

    var id: String {
        switch self {
        case .newTask: "newTask"
        case .task(let id): "task-\(id)"
        case .newJournalEntry: "newJournal"
        case .claudeRequests: "claudeRequests"
        case .claudeConnect(let id): "claudeConnect-\(id)"
        case .dayPlanner: "dayPlanner"
        case .journal(let moment): "journal-\(moment.rawValue)"
        case .prayer: "prayer"
        case .photoOfDay: "photoOfDay"
        case .mindfulPause(let app): "pause-\(app)"
        case .cleanUp: "cleanUp"
        }
    }
}

/// Home · three configurable modules · More (docs/ARCHITECTURE.md §4).
public struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: RootTab = .home
    @State private var homePath = NavigationPath()
    @State private var modulePaths: [AppModule: NavigationPath] = [:]
    @State private var morePath = NavigationPath()
    @State private var sheet: RootSheet?
    /// The charging state last seen, to notice plugging in and unplugging.
    @State private var power: PowerState = .unknown

    public init() {}

    public var body: some View {
        let primary = app.preferences.tabConfiguration.primary
        TabView(selection: $tab) {
            NavigationStack(path: $homePath) { HomeView() }
                .tabItem { Label("Home", systemImage: AppModule.home.symbol) }
                .tag(RootTab.home)
            ForEach(primary) { module in
                NavigationStack(path: modulePath(module)) { ModuleScreen(module: module) }
                    .tabItem { Label(module.title, systemImage: module.symbol) }
                    .tag(RootTab.module(module))
            }
            NavigationStack(path: $morePath) {
                MoreView()
                    .navigationDestination(for: AppModule.self) { ModuleScreen(module: $0) }
            }
            .tabItem { Label("More", systemImage: "ellipsis") }
            .badge(app.claudeRequestCount)
            .tag(RootTab.more)
        }
        .tint(StandardColor.textPrimary)
        // Light, Dark or System for every window. `preferredColorScheme(nil)` does not go back to
        // the system setting once Light or Dark was chosen, so the windows carry the choice.
        .onChange(of: app.preferences.appearance, initial: true) { old, appearance in
            appearance.applyToWindows(animated: old != appearance)
        }
        .onChange(of: app.preferences.accent, initial: true) { _, accent in StandardTheme.shared.accent = accent }
        // The hands-on tour starts on Home with every tab at its first screen, and follows the
        // tabs the user opens.
        .onChange(of: app.tour.isActive) { _, active in
            guard active else { return }
            homePath = NavigationPath()
            modulePaths = [:]
            morePath = NavigationPath()
            tab = .home
        }
        .onChange(of: tab) { _, tab in app.tour.opened(tab.tourScreen) }
        .sheet(item: $sheet, onDismiss: {
            app.showsDayPlanner = false
            app.showsEveningReflection = false
        }) { sheet in
            switch sheet {
            case .newTask: TaskEditor(task: nil)
            case .task(let id): TaskEditor(task: app.store.tasks.task(id: id))
            case .newJournalEntry: JournalEditor(entry: nil, day: Date())
            case .claudeRequests: NavigationStack { ClaudeRequestsView() }
            case .claudeConnect(let id): ClaudeConnectRequestView(requestID: id)
            case .dayPlanner: DayPlannerView().onAppear {
                    app.preferences.morningPlannerShownDay = DayMath.dayKey(Date(), calendar: app.store.planner.calendar)
                }
            case .journal(.morning): JournalEditor(entry: nil, day: Date(), moment: .morning)
            case .journal(.evening): EveningReflectionView().onAppear {
                    app.preferences.eveningReflectionShownDay = DayMath.dayKey(Date(), calendar: app.store.journal.calendar)
                }
            case .prayer: NavigationStack { PrayerTodayView() }
            case .photoOfDay: NavigationStack { PhotoOfDaySheet() }
            case .mindfulPause(let app): MindfulPauseView(appName: app)
            case .cleanUp: NavigationStack { CleanUpView() }
            }
        }
        // The day planner (in the morning by itself, or from Home). It never covers another sheet.
        .onChange(of: app.showsDayPlanner, initial: true) { _, shows in
            guard shows else { return }
            if sheet == nil { sheet = .dayPlanner } else if sheet != .dayPlanner { app.showsDayPlanner = false }
        }
        // The evening reflection, the same way.
        .onChange(of: app.showsEveningReflection, initial: true) { _, shows in
            guard shows else { return }
            if sheet == nil { sheet = .journal(.evening) } else if sheet != .journal(.evening) { app.showsEveningReflection = false }
        }
        .fullScreenCover(isPresented: Binding(get: { !app.preferences.onboardingCompleted }, set: { _ in })) {
            OnboardingView()
        }
        .onChange(of: app.pendingDeepLink) { _, link in
            guard let link else { return }
            app.pendingDeepLink = nil
            open(link, primary: primary)
        }
        .onAppear {
            if let link = app.pendingDeepLink {
                app.pendingDeepLink = nil
                open(link, primary: primary)
            }
        }
        // Standby and the charger (Settings → Standby → Charger).
        .onChange(of: watchesPower, initial: true) { _, on in
            UIDevice.current.isBatteryMonitoringEnabled = on
            power = on ? .current : .unknown
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in
            powerChanged(to: .current, active: scenePhase == .active)
        }
        .onChange(of: scenePhase) { _, phase in
            // Taken off the charger while STANDARD was in the background: standby closes on
            // return. Plugging in meanwhile does not open it (the user came back to use the app).
            guard phase == .active, watchesPower else { return }
            powerChanged(to: .current, active: true, opens: false)
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                if sheet == nil && app.preferences.onboardingCompleted && app.pendingDeepLink == nil {
                    app.openMorningPlannerIfDue()
                    app.openEveningReflectionIfDue()
                }
                try? await Task.sleep(for: .seconds(30))
            }
        }
        // Apply these after presentation modifiers so sheets inherit the same styling.
        .environment(\.standardDensity, app.preferences.density)
        .toggleStyle(StandardToggleStyle())
    }

    private func modulePath(_ module: AppModule) -> Binding<NavigationPath> {
        Binding(get: { modulePaths[module] ?? NavigationPath() }, set: { modulePaths[module] = $0 })
    }

    /// Battery monitoring is on only while it is needed: to open standby when plugged in, or
    /// to close it when unplugged.
    private var watchesPower: Bool {
        let standby = app.preferences.standby
        return standby.openWhenCharging || (app.isStandbyShowing && standby.closeWhenUnplugged)
    }

    private func powerChanged(to new: PowerState, active: Bool, opens: Bool = true) {
        let old = power
        power = new
        guard active, app.preferences.onboardingCompleted else { return }
        let presenter = StandbyPresenter.shared
        switch app.preferences.standby.powerAction(from: old, to: new, isShowing: presenter.isShowing) {
        case .open?:
            // Only over the main screens: plugging in should not cover an editor in use.
            if opens { presenter.show(page: nil, app: app, overOtherScreens: false) }
        case .close?:
            presenter.close()
        case nil:
            break
        }
    }

    private func open(_ link: DeepLink, primary: [AppModule]) {
        if case .standby(let page) = link {
            // Not before onboarding is done: standby would cover it.
            if app.preferences.onboardingCompleted { StandbyPresenter.shared.show(page: page, app: app) }
            return
        }
        // Standby covers the whole app, so any other link closes it first.
        if StandbyPresenter.shared.isShowing {
            StandbyPresenter.shared.close { follow(link, primary: primary) }
        } else {
            follow(link, primary: primary)
        }
    }

    private func follow(_ link: DeepLink, primary: [AppModule]) {
        switch link {
        case .module(let module): show(module, primary: primary)
        case .task(let id): sheet = .task(id)
        case .newTask: sheet = .newTask
        case .newJournalEntry: sheet = .newJournalEntry
        case .startFocus(let minutes):
            if let minutes, !app.focus.isActive {
                app.focus.start(configuration: FocusConfiguration(mode: .timer, focusMinutes: minutes), label: nil, category: nil, taskID: nil)
            }
            show(.focus, primary: primary)
        case .habit: show(.habits, primary: primary)
        case .collectionItem: show(.collector, primary: primary)
        case .claudeRequests: sheet = .claudeRequests
        case .claudeConnect(let id): sheet = .claudeConnect(id)
        case .dayPlanner: sheet = .dayPlanner
        case .journal(let moment): sheet = .journal(moment)
        case .prayer: sheet = .prayer
        case .photoOfDay: sheet = .photoOfDay
        case .mindfulPause(let app): sheet = .mindfulPause(app)
        case .cleanUp: sheet = .cleanUp
        case .standby: break  // handled in open(_:primary:)
        }
    }

    private func show(_ module: AppModule, primary: [AppModule]) {
        if module == .home {
            tab = .home
        } else if primary.contains(module) {
            tab = .module(module)
        } else {
            tab = .more
            morePath = NavigationPath()
            morePath.append(module)
        }
    }
}

extension AppearancePreference {
    var userInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    /// Sets the style on every window of the app, sheets and covers included; `.unspecified`
    /// follows the system again. Standby stays dark on its own (`StandbyHostingController`).
    ///
    /// It runs after the current update, not inside it: switching the windows while SwiftUI is
    /// still drawing the change (or a picker is still closing) left parts of the screen in the
    /// old style. With `animated` the switch fades instead of flashing.
    @MainActor func applyToWindows(animated: Bool = false) {
        let style = userInterfaceStyle
        DispatchQueue.main.async {
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                for window in scene.windows where window.overrideUserInterfaceStyle != style {
                    if animated, !UIAccessibility.isReduceMotionEnabled, !window.isHidden {
                        UIView.transition(with: window, duration: 0.3, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                            window.overrideUserInterfaceStyle = style
                        }
                    } else {
                        window.overrideUserInterfaceStyle = style
                    }
                }
            }
        }
    }
}

/// A module in a list: its icon in the accent colour (every module the same, so no colour seems
/// to mean more than another) and its name. At the accessibility text sizes the name stands
/// alone: next to the icon, words like "Knowledge" broke in the middle.
struct ModuleRowLabel: View {
    let module: AppModule
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            Text(module.title)
        } else {
            Label {
                Text(module.title)
            } icon: {
                Image(systemName: module.symbol).foregroundStyle(StandardColor.accent)
            }
        }
    }
}

extension AppModel {
    /// Changes waiting for the user: deletion requests and external commands.
    var claudeRequestCount: Int {
        let _ = store.changes.revision
        return store.claude.pendingDeletions().count + bridge.awaiting.count
    }
}

/// Every module not in the tab bar, plus Claude requests and Settings.
struct MoreView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let modules = app.preferences.tabConfiguration.moreModules.filter { $0 != .settings }
        List {
            let requests = app.claudeRequestCount
            if requests > 0 {
                Section {
                    NavigationLink {
                        ClaudeRequestsView()
                    } label: {
                        Label {
                            HStack {
                                Text("Claude requests")
                                Spacer()
                                Text("\(requests)").foregroundStyle(StandardColor.textSecondary)
                            }
                        } icon: {
                            Image(systemName: "sparkle").foregroundStyle(StandardColor.accent)
                        }
                    }
                }
            }
            Section {
                ForEach(modules) { module in
                    NavigationLink(value: module) { ModuleRowLabel(module: module) }
                }
            }
            Section {
                NavigationLink(value: AppModule.settings) { ModuleRowLabel(module: .settings) }
            }
        }
        .listStyle(.insetGrouped)
        .tourOverlay(.more)
        .standardScreen()
        .navigationTitle("More")
    }
}
