import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import SwiftUI

/// Settings → Journal: when the user writes (mornings, evenings, both or whenever), at what
/// times, reminders, whether the evening reflection opens by itself, the journal's design
/// and the lock.
struct JournalSettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var preferences = app.preferences
        let schedule = preferences.journalSchedule
        Form {
            Section {
                JournalStylePicker(selection: $preferences.journalStyle)
                    .listRowInsets(EdgeInsets(top: StandardSpacing.xs, leading: StandardSpacing.m,
                                              bottom: StandardSpacing.xs, trailing: StandardSpacing.m))
                Text(preferences.journalStyle.summary)
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.textSecondary)
            } header: { Text("Design").sectionText() }

            Section {
                Picker("I write", selection: $preferences.journalSchedule.moments) {
                    ForEach(JournalSchedule.Moments.allCases) { Text($0.title).tag($0) }
                }
                if schedule.includes(.morning) {
                    MinutesTimePicker(title: "Morning page", minutes: clamped(\.morningMinutes, JournalSchedule.morningRange))
                }
                if schedule.includes(.evening) {
                    MinutesTimePicker(title: "Evening reflection", minutes: clamped(\.eveningMinutes, JournalSchedule.eveningRange))
                }
            } header: { Text("When").sectionText() } footer: {
                Text(whenFooter(schedule)).sectionText()
            }

            if !schedule.moments.moments.isEmpty {
                Section {
                    Toggle("Remind me", isOn: $preferences.journalSchedule.reminders)
                    if schedule.includes(.evening) {
                        Toggle("Open the evening reflection", isOn: $preferences.journalSchedule.opensEveningReflection)
                    }
                } footer: {
                    Text("The evening reflection opens once, the first time you use STANDARD after the evening time, unless you already wrote that evening. It walks through your plan, your habits and your free time.")
                        .sectionText()
                }
            }

            Section {
                Toggle("Remind me", isOn: Binding(get: { preferences.photoOfDayReminder != nil }, set: { on in
                    preferences.photoOfDayReminder = on ? 18 * 60 : nil
                    if on { Task { _ = await app.reminders.requestAuthorization() } }
                }))
                .accessibilityIdentifier("journal.photoReminder")
                if preferences.photoOfDayReminder != nil {
                    MinutesTimePicker(title: "At", minutes: Binding(get: { preferences.photoOfDayReminder ?? 18 * 60 },
                                                                    set: { preferences.photoOfDayReminder = $0 }))
                }
            } header: { Text("Photo of the day").sectionText() } footer: {
                Text("A reminder to take one picture of your day, skipped on days that already have one. In December and January the journal plays your year in photos.")
                    .sectionText()
            }

            JournalLockSection()
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Journal")
        .onChange(of: app.preferences.journalSchedule) { _, schedule in
            if schedule.reminders { Task { _ = await app.reminders.requestAuthorization() } }
            app.preferencesDidChange()
        }
    }

    private func clamped(_ keyPath: WritableKeyPath<JournalSchedule, Int>, _ range: ClosedRange<Int>) -> Binding<Int> {
        Binding(get: { app.preferences.journalSchedule[keyPath: keyPath] },
                set: { app.preferences.journalSchedule[keyPath: keyPath] = min(max($0, range.lowerBound), range.upperBound) })
    }

    private func whenFooter(_ schedule: JournalSchedule) -> String {
        switch schedule.moments {
        case .off: "Write whenever you like. Prompts follow the time of day."
        case .morning: "A morning page looks ahead: what matters today. Times from 04:00 to 12:00."
        case .evening: "The evening reflection looks back at your day. Times from 16:00 to 23:30."
        case .both: "Mornings look ahead, evenings look back. Entries before 15:00 count as the morning page."
        }
    }
}

extension JournalSchedule {
    /// A short line for Settings rows.
    var summary: String {
        switch moments {
        case .off: "Whenever"
        case .morning: "Mornings · " + ActiveHours.clock(morningMinutes)
        case .evening: "Evenings · " + ActiveHours.clock(eveningMinutes)
        case .both: ActiveHours.clock(morningMinutes) + " & " + ActiveHours.clock(eveningMinutes)
        }
    }
}
