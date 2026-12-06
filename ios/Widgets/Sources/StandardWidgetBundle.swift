import SwiftUI
import WidgetKit

@main
struct StandardWidgetBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        AgendaWidget()
        TasksWidget()
        HabitsWidget()
        FocusWidget()
        ProgressWidget()
        SleepWidget()
        GoalsWidget()
        JournalWidget()
        CollectorWidget()
        InsightsWidget()
        LockScreenWidget()
        FocusLiveActivity()
    }
}
