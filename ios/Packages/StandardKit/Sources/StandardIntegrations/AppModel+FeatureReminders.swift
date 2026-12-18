import Foundation
import StandardData

/// The reminders of the features added in December 2026 (Clean up and the ones after it). Each kind has its own
/// switch in `preferences.featureReminders`, off until the user turns it on. A new feature adds its reminders to
/// `featureTimedReminders(now:)`, and its switch to the two checks below when its text changes with the day or with
/// data other than tasks, habits and events (those re-plan reminders anyway).
extension AppModel {
    func featureTimedReminders(now: Date = Date()) -> [TimedReminder] {
        cleanUpReminders(now: now) + dailyBriefingReminders(now: now)
    }

    /// Reminders are planned a week ahead; these are planned afresh each time the app opens, so the monthly
    /// clean-up reminder is planned in the week before the 1st with a count that is still right.
    var replansFeatureRemindersOnOpen: Bool {
        preferences.featureReminders.monthlyCleanUp || dailyAlertsEnabled
    }

    /// Whether a change in `domains` changes what these reminders say.
    func featureRemindersDepend(on domains: Set<DataDomain>) -> Bool {
        preferences.featureReminders.monthlyCleanUp && domains.contains(.goals)
    }
}
