import ActivityKit
import Foundation
import StandardCore
import StandardShared
import WidgetKit

/// Reloads every STANDARD widget timeline after the snapshot changed.
@MainActor
public final class WidgetCenterReloader: WidgetReloading {
    public init() {}
    public func reloadAll() { WidgetCenter.shared.reloadAllTimelines() }
}

/// Runs the focus Live Activity (Lock Screen and Dynamic Island). The activity shows a
/// system-rendered countdown to `phaseEndsAt`, so it stays correct without updates while
/// the app is suspended; the app updates it at phase changes, pause and resume.
@MainActor
public final class FocusLiveActivityPresenter: FocusActivityPresenting {
    private var current: Activity<FocusActivityAttributes>?

    public init() {
        current = Activity<FocusActivityAttributes>.activities.first
    }

    public func show(_ state: FocusTimerState, label: String) {
        end(nil)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = FocusActivityAttributes(label: label, category: state.category)
        let content = ActivityContent(state: FocusActivityAttributes.ContentState(state: state), staleDate: state.phaseEndsAt)
        current = try? Activity.request(attributes: attributes, content: content, pushType: nil)
    }

    public func update(_ state: FocusTimerState) {
        guard let activity = current ?? Activity<FocusActivityAttributes>.activities.first else { return }
        current = activity
        let content = ActivityContent(state: FocusActivityAttributes.ContentState(state: state), staleDate: state.phaseEndsAt)
        Task { await activity.update(content) }
    }

    public func end(_ state: FocusTimerState?) {
        let activities = Activity<FocusActivityAttributes>.activities
        current = nil
        let finalContent = state.map { ActivityContent(state: FocusActivityAttributes.ContentState(state: $0), staleDate: nil) }
        Task {
            for activity in activities {
                await activity.end(finalContent, dismissalPolicy: .immediate)
            }
        }
    }
}
