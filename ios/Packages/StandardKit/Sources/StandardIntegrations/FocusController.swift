import Foundation
import Observation
import StandardCore
import StandardData
import StandardShared

/// Runs the focus timer (`FocusTimerState` from StandardCore). The state is kept in the App
/// Group so the widget and the Live Activity show the same timer, and it survives relaunches
/// because every transition is computed from timestamps, not from a running process.
@MainActor
@Observable
public final class FocusController {
    public private(set) var state: FocusTimerState?
    /// Set when a session ends; the UI shows a short summary.
    public private(set) var lastFinished: FocusSession?

    @ObservationIgnored private let store: DataStore
    @ObservationIgnored private let shared: SharedStore
    @ObservationIgnored private let reminders: ReminderScheduling
    @ObservationIgnored private let activity: FocusActivityPresenting
    @ObservationIgnored private let widgets: WidgetReloading
    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private var boundaryTask: Task<Void, Never>?

    public init(store: DataStore, shared: SharedStore, reminders: ReminderScheduling, activity: FocusActivityPresenting,
                widgets: WidgetReloading, preferences: PreferencesStore) {
        self.store = store
        self.shared = shared
        self.reminders = reminders
        self.activity = activity
        self.widgets = widgets
        self.preferences = preferences
        state = shared.loadFocusState()
    }

    public var isActive: Bool { state?.status == .running || state?.status == .paused }

    public func start(configuration: FocusConfiguration, label: String?, category: String?, taskID: UUID?, now: Date = Date()) {
        if isActive { stop(now: now) }
        var timer = FocusTimerState(configuration: configuration)
        timer.start(now: now, label: label, category: category, taskID: taskID)
        state = timer
        activity.show(timer, label: label ?? "Focus")
        persist()
    }

    public func pause(now: Date = Date()) {
        guard var timer = state, timer.status == .running else { return }
        timer.pause(now: now)
        state = timer
        activity.update(timer)
        persist()
    }

    public func resume(now: Date = Date()) {
        guard var timer = state, timer.status == .paused else { return }
        timer.resume(now: now)
        state = timer
        activity.update(timer)
        persist()
    }

    public func skipPhase(now: Date = Date()) {
        guard var timer = state, isActive else { return }
        let events = timer.skipPhase(now: now)
        state = timer
        handle(events, now: now)
    }

    /// Ends the session early; focused time so far is recorded.
    public func stop(now: Date = Date()) {
        guard var timer = state, isActive else { return }
        timer.stop(now: now)
        state = timer
        finish(timer, now: now)
    }

    /// Advances through phase boundaries that passed (call on foreground and from the scheduled task).
    public func tick(now: Date = Date()) {
        guard var timer = state, timer.status == .running else { return }
        let events = timer.tick(now: now)
        guard !events.isEmpty else { return }
        state = timer
        handle(events, now: now)
    }

    /// Picks up changes made by the widget (start/stop) and the persisted state.
    public func reload(now: Date = Date()) {
        state = shared.loadFocusState()
        tick(now: now)
        scheduleBoundary()
    }

    /// Applies focus actions queued by widgets.
    public func apply(_ actions: [WidgetIntentAction]) {
        for action in actions {
            switch action.kind {
            case .startFocus(let minutes):
                start(configuration: FocusConfiguration(mode: .timer, focusMinutes: minutes), label: nil, category: nil, taskID: nil,
                      now: action.createdAt)
            case .stopFocus:
                stop(now: action.createdAt)
            default:
                break
            }
        }
    }

    public func dismissSummary() { lastFinished = nil }

    // MARK: Private

    private func handle(_ events: [FocusTimerState.Event], now: Date) {
        guard let timer = state else { return }
        if events.contains(.sessionFinished) {
            finish(timer, now: now)
        } else {
            activity.update(timer)
            persist()
        }
    }

    private func finish(_ timer: FocusTimerState, now: Date) {
        boundaryTask?.cancel()
        reminders.cancelFocusAlerts()
        lastFinished = try? store.focus.record(timer, endedAt: now)
        activity.end(timer)
        state = nil
        shared.saveFocusState(nil)
        widgets.reloadAll()
    }

    private func persist() {
        shared.saveFocusState(state)
        reminders.cancelFocusAlerts()
        if let timer = state, timer.status == .running, let end = timer.phaseEndsAt, preferences.notifications.focusPhaseAlerts {
            let title = timer.phase == .focus ? "Focus block complete" : "Break is over"
            let body = timer.phase == .focus ? "Time for a break." : "Ready for the next focus block?"
            reminders.scheduleFocusPhaseEnd(at: end, title: title, body: body)
        }
        scheduleBoundary()
        widgets.reloadAll()
    }

    /// While the app is open, advance exactly at the next phase boundary.
    private func scheduleBoundary() {
        boundaryTask?.cancel()
        guard let timer = state, timer.status == .running, let end = timer.phaseEndsAt else { return }
        let delay = max(0, end.timeIntervalSinceNow) + 0.2
        boundaryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.tick()
        }
    }
}
