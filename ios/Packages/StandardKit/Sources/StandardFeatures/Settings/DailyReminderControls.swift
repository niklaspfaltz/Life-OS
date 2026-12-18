import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import SwiftUI

private struct DailyAlertSwitch: View {
    @Environment(AppModel.self) private var app
    let title: String
    @Binding var enabled: Bool
    @State private var denied = false

    var body: some View {
        Toggle(title, isOn: $enabled)
            .onChange(of: enabled) { _, on in
                denied = false
                guard on else { return }
                Task {
                    let allowed = await app.reminders.requestAuthorization()
                    guard enabled else { return }
                    denied = !allowed
                    if allowed { app.preferencesDidChange() }
                }
            }
        if denied && enabled {
            Text("Allow notifications for Life OS in iPhone Settings to receive this reminder.")
                .font(StandardFont.footnote).foregroundStyle(StandardColor.warning)
        }
    }
}

struct MorningBriefingControls: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var preferences = app.preferences
        DailyAlertSwitch(title: "Morning briefing", enabled: $preferences.featureReminders.daily.morningBriefing)
        if preferences.featureReminders.daily.morningBriefing {
            MinutesTimePicker(title: "Briefing time", minutes: $preferences.featureReminders.daily.briefingMinutes)
            Text("One alert with the first appointment, up to three tasks and the forecast when available. Titles may appear on your Lock Screen.")
                .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct BedtimeReminderControls: View {
    @Environment(AppModel.self) private var app
    var showPlanSettings = true

    var body: some View {
        @Bindable var preferences = app.preferences
        let daily = preferences.featureReminders.daily
        if showPlanSettings {
            Stepper("Sleep goal · \(FreeTimeLog.duration(daily.sleepGoalMinutes))",
                    value: $preferences.featureReminders.daily.sleepGoalMinutes, in: 60...960, step: 15)
            Stepper("Get ready · \(daily.preparationMinutes) min",
                    value: $preferences.featureReminders.daily.preparationMinutes, in: 0...240, step: 5)
        }
        DailyAlertSwitch(title: "Bedtime reminder", enabled: $preferences.featureReminders.daily.bedtimeReminder)
        if daily.bedtimeReminder {
            Stepper("Notify \(daily.bedtimeLeadMinutes) min before bed",
                    value: $preferences.featureReminders.daily.bedtimeLeadMinutes, in: 5...180, step: 5)
        }
    }
}

struct BedtimeCard: View {
    @Environment(AppModel.self) private var app
    let now: Date

    var body: some View {
        let _ = app.externalChangeCount
        if let plan = app.bedtimeForTomorrow(now: now) {
            NavigationLink {
                BedtimeSettingsView()
            } label: {
                StandardCard {
                    HStack(spacing: StandardSpacing.s) {
                        Image(systemName: "moon.stars").foregroundStyle(StandardColor.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                            Text(plan.summary).font(StandardFont.headline)
                            Text("Tomorrow · \(plan.appointment.start.formatted(date: .omitted, time: .shortened)) \(plan.appointment.title)")
                                .font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").foregroundStyle(StandardColor.textSecondary)
                            .accessibilityHidden(true)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }
}

struct BedtimeSettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            Section {
                if let plan = app.bedtimeForTomorrow() {
                    Text(plan.summary).font(StandardFont.headline)
                    LabeledContent("Wake up", value: plan.wake.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent(plan.appointment.title, value: plan.appointment.start.formatted(date: .abbreviated, time: .shortened))
                } else {
                    Text("No timed appointment tomorrow. No bedtime reminder is planned for it.")
                }
            } header: { Text("Tomorrow").sectionText() }
            Section {
                BedtimeReminderControls()
            } footer: {
                Text("Include any travel in your getting-ready time. The helper works back from the first appointment that blocks time.").sectionText()
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Bedtime helper")
        .navigationBarTitleDisplayMode(.inline)
    }
}
