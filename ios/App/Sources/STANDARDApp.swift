import AppIntents
import StandardCore
import StandardData
import StandardDesign
import StandardFeatures
import StandardIntegrations
import StandardShared
import SwiftUI

@main
struct STANDARDApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var launch: AppLaunch

    init() {
        let launch = AppLaunch.make()
        if case .ready(let model) = launch {
            // Before the first frame, so the chosen accent shows from the start.
            StandardTheme.shared.accent = model.preferences.accent
            AppDependencyManager.shared.add(dependency: model)
            WidgetActionSink.drainNow = { [weak model] in model?.applyWidgetActions() }
            // Background pushes can launch the app without a window, so the delegate gets the model here.
            AppDelegate.model = model
            model.bridge.requestDeviceToken = { UIApplication.shared.registerForRemoteNotifications() }
        }
        _launch = State(initialValue: launch)
    }

    var body: some Scene {
        WindowGroup {
            switch launch {
            case .ready(let model):
                RootView()
                    .overlay {
                        if !ProcessInfo.processInfo.arguments.contains(AppLaunch.uiTestingArgument) {
                            LaunchProgress(loading: model.isLoadingDay)
                        }
                    }
                    .environment(model)
                    .onOpenURL { model.open($0) }
                    .onAppear { delegate.deliverPendingLink() }
            case .failed(let message):
                LaunchErrorView(message: message)
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard case .ready(let model) = launch else { return }
            switch phase {
            case .active:
                model.start()
                model.becameActive()
            case .background:
                model.enteredBackground()
                BackgroundRefresh.schedule()
            default:
                break
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            BackgroundRefresh.schedule()
            await AppDelegate.model?.backgroundRefresh()
        }
    }
}

/// Builds the app's object graph once at launch.
@MainActor
enum AppLaunch {
    case ready(AppModel)
    case failed(String)

    /// UI tests launch with this argument: in-memory data, fresh preferences, no iCloud.
    static let uiTestingArgument = "--uitesting"

    static func make() -> AppLaunch {
        let uiTesting = ProcessInfo.processInfo.arguments.contains(uiTestingArgument)
        let preferences: PreferencesStore
        if uiTesting {
            let suite = "standard.uitests"
            UserDefaults.standard.removePersistentDomain(forName: suite)
            preferences = PreferencesStore(defaults: UserDefaults(suiteName: suite))
        } else {
            preferences = PreferencesStore(cloud: UbiquitousKeyValueMirror())
        }
        do {
            let (container, mode) = try StandardContainer.make(cloudSync: preferences.iCloudSync && !uiTesting, inMemory: uiTesting)
            let store = DataStore(container: container, storageMode: mode)
            if uiTesting, ProcessInfo.processInfo.arguments.contains(DemoData.argument) {
                DemoData.seed(store, preferences: preferences)
            }
            let calendarProvider = EventKitCalendarProvider(preferences: preferences)
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let model = AppModel(store: store, preferences: preferences, secrets: uiTesting ? EphemeralSecretStore() : KeychainStore(),
                                 calendarProvider: calendarProvider, health: HealthKitProvider(),
                                 reminders: NotificationScheduler(), widgets: WidgetCenterReloader(),
                                 liveActivity: FocusLiveActivityPresenter(), appleReminders: calendarProvider,
                                 authenticator: LocalAuthenticator(), attester: uiTesting ? nil : DeviceCheckAttester(),
                                 mailReader: uiTesting ? nil : NetworkMailboxReader(),
                                 mailSender: uiTesting ? nil : NetworkMailSender(), oauthAuthorizer: WebOAuthAuthorizer(),
                                 oauthConfigurations: MailOAuthSettings.fromBundle(),
                                 weatherLocator: uiTesting ? nil : DeviceWeatherLocator(),
                                 stateDirectory: support)
            // Apple Calendar or Reminders changed outside STANDARD.
            calendarProvider.onChange = { [weak model] in model?.externalCalendarDidChange() }
            // A sheet that depends on the time of day would make UI tests flaky.
            if uiTesting {
                model.opensMorningPlanner = false
                model.opensEveningReflection = false
            }
            return .ready(model)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

/// Shown when the database cannot be opened. Nothing is deleted or reset automatically.
struct LaunchErrorView: View {
    let message: String

    var body: some View {
        VStack(spacing: StandardSpacing.m) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(StandardColor.warning)
            Text("Life OS could not open your data")
                .font(StandardFont.title)
                .multilineTextAlignment(.center)
            Text("Your data has not been changed or deleted. Restart the app; if this keeps happening, make sure your iPhone has free storage and is updated.")
                .font(StandardFont.callout)
                .foregroundStyle(StandardColor.textSecondary)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(StandardColor.textTertiary)
                .textSelection(.enabled)
        }
        .padding(StandardSpacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StandardColor.background)
    }
}

/// Secrets for UI-test runs: kept in memory so tests never touch the simulator keychain.
private final class EphemeralSecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    func data(for key: String) -> Data? {
        lock.withLock { values[key] }
    }

    func set(_ data: Data?, for key: String) {
        lock.withLock { values[key] = data }
    }
}

private struct LaunchProgress: View {
    let loading: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expired = false
    @State private var spinning = false

    var body: some View {
        ZStack {
            if loading && !expired {
                StandardColor.background.ignoresSafeArea()
                VStack(spacing: StandardSpacing.m) {
                    ZStack {
                        Circle().stroke(StandardColor.separator, lineWidth: 3)
                        Circle().trim(from: 0.05, to: 0.38)
                            .stroke(StandardColor.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(spinning ? 360 : 0))
                    }
                    .frame(width: 44, height: 44)
                    Text("Life OS").font(StandardFont.title).foregroundStyle(StandardColor.textPrimary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading your day")
                .onAppear {
                    if !reduceMotion {
                        withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) { spinning = true }
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: loading && !expired)
        .allowsHitTesting(false)
        .task {
            guard loading else { return }
            try? await Task.sleep(for: .milliseconds(1500))
            expired = true
        }
    }
}
