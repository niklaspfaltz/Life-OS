import StandardCore
import StandardDesign
import StandardShared
import SwiftUI
import WidgetKit

@main
struct StandardWidgetBundle: WidgetBundle {
    init() {
        // The Live Activity has no timeline provider: it takes the accent the app last saved.
        StandardTheme.shared.accent = SharedStore.shared.loadSnapshot().accentPreset
    }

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
