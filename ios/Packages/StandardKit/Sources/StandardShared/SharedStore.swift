import Foundation
import StandardCore

/// Identifiers shared by the app and the widget extension. The App Group identifier is read
/// from Info.plist (`StandardAppGroup`, set from `ios/Config/Base.xcconfig`) so it follows the
/// developer's bundle prefix without code changes.
public enum StandardIdentifiers {
    public static var appGroup: String {
        Bundle.main.object(forInfoDictionaryKey: "StandardAppGroup") as? String ?? "group.com.example.standard"
    }

    public static let widgetKinds = WidgetKinds()

    public struct WidgetKinds: Sendable {
        public let today = "TodayWidget"
        public let agenda = "AgendaWidget"
        public let tasks = "TasksWidget"
        public let habits = "HabitsWidget"
        public let sleep = "SleepWidget"
        public let goals = "GoalsWidget"
        public let focus = "FocusWidget"
        public let progress = "ProgressWidget"
        public let journal = "JournalWidget"
        public let collector = "CollectorWidget"
        public let insights = "InsightsWidget"
        public let lockScreen = "LockScreenWidget"

        public var all: [String] { [today, agenda, tasks, habits, sleep, goals, focus, progress, journal, collector, insights, lockScreen] }
    }
}

/// JSON files in the App Group container: the widget snapshot, the widget action queue and the
/// running focus timer. Both processes use file coordination so writes never interleave.
public final class SharedStore: @unchecked Sendable {
    public static let shared = SharedStore()
    public let hasSharedContainer: Bool

    private let directory: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directory: URL? = nil) {
        let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: StandardIdentifiers.appGroup)
        self.hasSharedContainer = directory != nil || container != nil
        self.directory = directory ?? container ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    private var snapshotURL: URL { directory.appendingPathComponent("widget-snapshot.json") }
    private var queueURL: URL { directory.appendingPathComponent("widget-actions.json") }
    private var focusURL: URL { directory.appendingPathComponent("focus-state.json") }

    // MARK: Snapshot

    public func loadSnapshot() -> WidgetSnapshot {
        read(WidgetSnapshot.self, from: snapshotURL) ?? .empty
    }

    public func saveSnapshot(_ snapshot: WidgetSnapshot) {
        write(snapshot, to: snapshotURL)
    }

    // MARK: Widget action queue

    /// Called by widget intents: records the action and updates the snapshot optimistically.
    public func enqueue(_ action: WidgetIntentAction) {
        coordinate(queueURL) { url in
            var queue = self.read(WidgetActionQueue.self, from: url) ?? WidgetActionQueue()
            queue.enqueue(action)
            self.write(queue, to: url, coordinated: false)
        }
        saveSnapshot(loadSnapshot().applying(action, now: Date()))
    }

    /// Called by the app: returns and removes every queued action.
    public func drainActions() -> [WidgetIntentAction] {
        var drained: [WidgetIntentAction] = []
        coordinate(queueURL) { url in
            var queue = self.read(WidgetActionQueue.self, from: url) ?? WidgetActionQueue()
            drained = queue.drain()
            self.write(queue, to: url, coordinated: false)
        }
        return drained
    }

    // MARK: Focus timer (shared so widgets and the Live Activity show the same state)

    public func loadFocusState() -> FocusTimerState? {
        read(FocusTimerState.self, from: focusURL)
    }

    public func saveFocusState(_ state: FocusTimerState?) {
        if let state {
            write(state, to: focusURL)
        } else {
            try? FileManager.default.removeItem(at: focusURL)
        }
    }

    // MARK: File access

    private func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    private func write<T: Encodable>(_ value: T, to url: URL, coordinated: Bool = true) {
        guard let data = try? encoder.encode(value) else { return }
        if coordinated {
            coordinate(url) { target in try? data.write(to: target, options: .atomic) }
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func coordinate(_ url: URL, _ body: (URL) -> Void) {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var error: NSError?
        coordinator.coordinate(writingItemAt: url, options: [], error: &error) { target in body(target) }
    }
}

/// `standard://` deep links used by widgets, notifications and App Intents.
public enum DeepLink: Hashable, Sendable {
    case module(AppModule)
    case task(UUID)
    case newTask
    case newJournalEntry
    case startFocus(minutes: Int?)
    case habit(UUID)
    case collectionItem(UUID)
    case claudeRequests
    case claudeConnect(String)
    /// The day planner sheet (the morning reminder opens it).
    case dayPlanner
    /// The journal at a moment: the morning page editor or the evening reflection.
    case journal(JournalMoment)
    /// Today's prayer times (prayer reminders open it).
    case prayer
    /// Take or pick today's photo for the journal.
    case photoOfDay
    /// The breathing pause before an app (opened by the Mindful Pause shortcut action).
    case mindfulPause(app: String)
    /// Standby, at a page or at the first enabled page (`standard://standby/weather`). Opened by
    /// the Open Standby shortcut action, for example in a "when connected to power" automation.
    case standby(page: StandbyPage?)
    /// Settings → Clean up (the monthly clean-up reminder opens it).
    case cleanUp

    public init?(url: URL) {
        guard url.scheme == "standard", let host = url.host() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch (host, parts.first) {
        case ("tasks", "new"): self = .newTask
        case ("tasks", let id?): guard let uuid = UUID(uuidString: id) else { return nil }; self = .task(uuid)
        case ("journal", "new"): self = .newJournalEntry
        case ("journal", "morning"): self = .journal(.morning)
        case ("journal", "evening"): self = .journal(.evening)
        case ("focus", "start"): self = .startFocus(minutes: query.first { $0.name == "minutes" }?.value.flatMap { Int($0) })
        case ("habits", let id?): guard let uuid = UUID(uuidString: id) else { return nil }; self = .habit(uuid)
        case ("collector", let id?): guard let uuid = UUID(uuidString: id) else { return nil }; self = .collectionItem(uuid)
        case ("claude", "requests"): self = .claudeRequests
        case ("claude", "connect"):
            guard parts.count == 1, query.count == 1, query.first?.name == "request",
                  let id = query.first?.value, id.utf8.count == 32,
                  id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") })
            else { return nil }
            self = .claudeConnect(id)
        case ("planner", "day"): self = .dayPlanner
        case ("faith", "today"): self = .prayer
        case ("journal", "photo"): self = .photoOfDay
        case ("pause", _):
            guard let app = query.first(where: { $0.name == "app" })?.value, !app.isEmpty else { return nil }
            self = .mindfulPause(app: String(app.prefix(60)))
        case (let name, let page) where name.lowercased() == "standby":
            // An unknown page (from a newer version, or a typo) still opens standby.
            self = .standby(page: page.flatMap { raw in
                StandbyPage(rawValue: raw) ?? StandbyPage.allCases.first { $0.rawValue.lowercased() == raw.lowercased() }
            })
        case ("cleanup", nil): self = .cleanUp
        case (let name, nil):
            guard let module = AppModule(rawValue: name) ?? AppModule.allCases.first(where: { $0.rawValue.lowercased() == name.lowercased() })
            else { return nil }
            self = .module(module)
        default: return nil
        }
    }

    public var url: URL {
        let text: String
        switch self {
        case .module(let module): text = "standard://\(module.rawValue)"
        case .task(let id): text = "standard://tasks/\(id.uuidString)"
        case .newTask: text = "standard://tasks/new"
        case .newJournalEntry: text = "standard://journal/new"
        case .startFocus(let minutes): text = "standard://focus/start" + (minutes.map { "?minutes=\($0)" } ?? "")
        case .habit(let id): text = "standard://habits/\(id.uuidString)"
        case .collectionItem(let id): text = "standard://collector/\(id.uuidString)"
        case .claudeRequests: text = "standard://claude/requests"
        case .claudeConnect(let id): text = "standard://claude/connect?request=\(id)"
        case .dayPlanner: text = "standard://planner/day"
        case .journal(let moment): text = "standard://journal/\(moment.rawValue)"
        case .prayer: text = "standard://faith/today"
        case .photoOfDay: text = "standard://journal/photo"
        case .mindfulPause(let app):
            var components = URLComponents(string: "standard://pause")!
            components.queryItems = [URLQueryItem(name: "app", value: app)]
            return components.url!
        case .standby(let page): text = "standard://standby" + (page.map { "/\($0.rawValue)" } ?? "")
        case .cleanUp: text = "standard://cleanup"
        }
        return URL(string: text)!
    }
}
