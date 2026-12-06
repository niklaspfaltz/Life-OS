import ActivityKit
import AppIntents
import Foundation
import StandardCore
import StandardShared

/// Intents behind the buttons in widgets and the focus Live Activity. Compiled into the app
/// and the widget extension. They only queue the action in the App Group and update the
/// widget snapshot; the app applies the queue to its data (immediately when the intent runs
/// in the app's process, otherwise the next time the app becomes active).
enum WidgetIntentRunner {
    static func enqueue(_ kind: WidgetIntentAction.Kind) async {
        let now = Date()
        SharedStore.shared.enqueue(WidgetIntentAction(kind: kind, createdAt: now, day: Calendar.current.startOfDay(for: now)))
        await MainActor.run { WidgetActionSink.drainNow?() }
    }
}

struct CompleteTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Task"
    static let isDiscoverable = false

    @Parameter(title: "Task ID")
    var taskID: String

    init() {}

    init(taskID: UUID) {
        self.taskID = taskID.uuidString
    }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: taskID) { await WidgetIntentRunner.enqueue(.completeTask(id)) }
        return .result()
    }
}

struct ToggleHabitIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Off Habit"
    static let isDiscoverable = false

    @Parameter(title: "Habit ID")
    var habitID: String

    init() {}

    init(habitID: UUID) {
        self.habitID = habitID.uuidString
    }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: habitID) { await WidgetIntentRunner.enqueue(.toggleHabit(id)) }
        return .result()
    }
}

/// A Live Activity intent, so the system runs it in the app's process and the app may start
/// the Live Activity even from the background (widget button, Siri, Shortcuts).
struct StartFocusIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Focus"
    static let description = IntentDescription("Starts a focus timer in STANDARD.")

    @Parameter(title: "Minutes", default: 25)
    var minutes: Int

    init() {}

    init(minutes: Int) {
        self.minutes = minutes
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let clamped = min(max(minutes, 1), 240)
        await WidgetIntentRunner.enqueue(.startFocus(minutes: clamped))
        return .result(dialog: "Focus started for \(clamped) minutes.")
    }
}

struct StopFocusIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Focus"
    static let description = IntentDescription("Ends the running focus session. The time focused so far is kept.")

    init() {}

    func perform() async throws -> some IntentResult {
        await WidgetIntentRunner.enqueue(.stopFocus)
        // The app ends the Live Activity when it applies the action; if it could not run, end it here.
        for activity in Activity<FocusActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        return .result()
    }
}
