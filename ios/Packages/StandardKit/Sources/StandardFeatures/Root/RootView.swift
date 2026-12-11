import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import StandardShared

enum RootTab: Hashable {
    case home
    case module(AppModule)
    case more
}

/// Sheets opened from deep links (widgets, notifications, App Intents).
enum RootSheet: Identifiable, Equatable {
    case newTask
    case task(UUID)
    case newJournalEntry
    case claudeRequests
    case dayPlanner
    case journal(JournalMoment)
    case prayer
    case photoOfDay
    case mindfulPause(String)

    var id: String {
        switch self {
        case .newTask: "newTask"
        case .task(let id): "task-\(id)"
        case .newJournalEntry: "newJournal"
        case .claudeRequests: "claudeRequests"
        case .dayPlanner: "dayPlanner"
        case .journal(let moment): "journal-\(moment.rawValue)"
        case .prayer: "prayer"
        case .photoOfDay: "photoOfDay"
        case .mindfulPause(let app): "pause-\(app)"
        }
    }
}

/// Home · three configurable modules · More (docs/ARCHITECTURE.md §4).
public struct RootView: View {
    @Environment(AppModel.self) private var app
    @State private var tab: RootTab = .home
    @State private var morePath = NavigationPath()
    @State private var sheet: RootSheet?

    public init() {}

    public var body: some View {
        let primary = app.preferences.tabConfiguration.primary
        TabView(selection: $tab) {
            NavigationStack { HomeView() }
                .tabItem { Label("Home", systemImage: AppModule.home.symbol) }
                .tag(RootTab.home)
            ForEach(primary) { module in
                NavigationStack { ModuleScreen(module: module) }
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
        .preferredColorScheme(app.preferences.appearance.colorScheme)
        .environment(\.standardDensity, app.preferences.density)
        .onChange(of: app.preferences.accent, initial: true) { _, accent in StandardTheme.shared.accent = accent }
        .sheet(item: $sheet, onDismiss: {
            app.showsDayPlanner = false
            app.showsEveningReflection = false
        }) { sheet in
            switch sheet {
            case .newTask: TaskEditor(task: nil)
            case .task(let id): TaskEditor(task: app.store.tasks.task(id: id))
            case .newJournalEntry: JournalEditor(entry: nil, day: Date())
            case .claudeRequests: NavigationStack { ClaudeRequestsView() }
            case .dayPlanner: DayPlannerView()
            case .journal(.morning): JournalEditor(entry: nil, day: Date(), moment: .morning)
            case .journal(.evening): EveningReflectionView()
            case .prayer: NavigationStack { PrayerTodayView() }
            case .photoOfDay: NavigationStack { PhotoOfDaySheet() }
            case .mindfulPause(let app): MindfulPauseView(appName: app)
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
    }

    private func open(_ link: DeepLink, primary: [AppModule]) {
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
        case .dayPlanner: sheet = .dayPlanner
        case .journal(let moment): sheet = .journal(moment)
        case .prayer: sheet = .prayer
        case .photoOfDay: sheet = .photoOfDay
        case .mindfulPause(let app): sheet = .mindfulPause(app)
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
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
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
                    NavigationLink(value: module) {
                        Label {
                            Text(module.title)
                        } icon: {
                            Image(systemName: module.symbol).foregroundStyle(module.tint)
                        }
                    }
                }
            }
            Section {
                NavigationLink(value: AppModule.settings) {
                    Label {
                        Text(AppModule.settings.title)
                    } icon: {
                        Image(systemName: AppModule.settings.symbol).foregroundStyle(AppModule.settings.tint)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .navigationTitle("More")
    }
}
