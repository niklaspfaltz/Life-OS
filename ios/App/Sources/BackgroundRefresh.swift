import BackgroundTasks
import Foundation
import StandardCore

/// Background app refresh: iOS wakes STANDARD now and then (see RefreshSchedule), and STANDARD
/// brings Claude's copy of the day up to date and refreshes the widgets.
enum BackgroundRefresh {
    /// Also in Info.plist (BGTaskSchedulerPermittedIdentifiers, project.yml). Not derived from
    /// the bundle identifier, so it still matches when the app is signed under another one.
    static let identifier = "standard.daily-refresh"

    /// Asks for the next wake-up; a newer request replaces an older one.
    static func schedule(now: Date = Date()) {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = RefreshSchedule.nextRun(after: now, calendar: .current)
        // Not allowed (Background App Refresh off, or the simulator): the app still refreshes when opened.
        try? BGTaskScheduler.shared.submit(request)
    }
}
