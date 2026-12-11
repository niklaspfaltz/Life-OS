import AppIntents
import Foundation
import StandardCore
import StandardIntegrations
import StandardShared

/// Siri and Shortcuts actions. They run in the app's process and use the app's `AppModel`
/// (registered with `AppDependencyManager` at launch), so every change takes the same path
/// as a change made in the app.
struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Task"
    static let description = IntentDescription("Adds a task to STANDARD.")

    @Parameter(title: "Task")
    var taskTitle: String

    @Parameter(title: "Due today", default: false)
    var dueToday: Bool

    @Dependency
    private var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let title = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw $taskTitle.needsValueError("What is the task?") }
        let due = dueToday ? Calendar.current.startOfDay(for: Date()) : nil
        _ = try app.store.tasks.create(TaskDraft(title: title, dueDate: due, dueHasTime: false, priority: TaskPriority.none))
        return .result(dialog: "Added “\(title)” to STANDARD.")
    }
}

/// Opens STANDARD at a place in the app.
struct OpenPlannerIntent: AppIntent {
    static let title: LocalizedStringResource = "Plan My Day"
    static let description = IntentDescription("Opens today's plan in STANDARD.")
    static let openAppWhenRun = true

    @Dependency
    private var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        app.open(DeepLink.module(.planner).url)
        return .result()
    }
}

struct NewJournalEntryIntent: AppIntent {
    static let title: LocalizedStringResource = "Write Journal Entry"
    static let description = IntentDescription("Opens a new journal entry in STANDARD.")
    static let openAppWhenRun = true

    @Dependency
    private var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        app.open(DeepLink.newJournalEntry.url)
        return .result()
    }
}

/// For a Shortcuts automation "When <app> is opened": shows STANDARD's breathing pause first.
/// Right after the user chose to continue it opens the app again instead, so the automation
/// does not loop.
struct MindfulPauseIntent: AppIntent {
    static let title: LocalizedStringResource = "Mindful Pause"
    static let description = IntentDescription("Shows a short breathing pause in STANDARD before an app. Use it in an automation that runs when the app is opened.")

    @Parameter(title: "App name")
    var appName: String

    @Dependency
    private var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        guard let url = app.mindfulPauseTarget(appName: appName) else {
            throw $appName.needsValueError("Which app is this pause for?")
        }
        return .result(opensIntent: OpenURLIntent(url))
    }
}

struct StandardShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddTaskIntent(),
                    phrases: ["Add a task in \(.applicationName)", "New \(.applicationName) task"],
                    shortTitle: "Add Task", systemImageName: "checklist")
        AppShortcut(intent: StartFocusIntent(),
                    phrases: ["Start focus in \(.applicationName)", "Start a \(.applicationName) focus session"],
                    shortTitle: "Start Focus", systemImageName: "timer")
        AppShortcut(intent: StopFocusIntent(),
                    phrases: ["Stop focus in \(.applicationName)", "End my \(.applicationName) focus session"],
                    shortTitle: "Stop Focus", systemImageName: "stop.circle")
        AppShortcut(intent: OpenPlannerIntent(),
                    phrases: ["Plan my day in \(.applicationName)", "Show my \(.applicationName) planner"],
                    shortTitle: "Plan My Day", systemImageName: "calendar")
        AppShortcut(intent: MindfulPauseIntent(),
                    phrases: ["Mindful pause in \(.applicationName)"],
                    shortTitle: "Mindful Pause", systemImageName: "wind")
        AppShortcut(intent: NewJournalEntryIntent(),
                    phrases: ["Write in my \(.applicationName) journal", "New \(.applicationName) journal entry"],
                    shortTitle: "Journal", systemImageName: "book")
    }
}
