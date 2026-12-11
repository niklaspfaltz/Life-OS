import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Which Apple calendars STANDARD uses, grouped by account ("iCloud", "School", "Google").
/// A group switch turns all of its calendars on or off; hidden calendars are left out of the
/// planner, Home, widgets and Claude.
struct CalendarChoiceSections: View {
    @Environment(AppModel.self) private var app
    let calendars: [CalendarInfo]

    var body: some View {
        let groups = Dictionary(grouping: calendars, by: \.sourceTitle).sorted { $0.key < $1.key }
        ForEach(groups, id: \.key) { group in
            Section {
                if group.value.count > 1 {
                    Toggle(isOn: groupBinding(group.value)) {
                        Text("Use all of \(group.key.isEmpty ? "this account" : group.key)").font(StandardFont.callout.weight(.semibold))
                    }
                }
                ForEach(group.value) { calendar in
                    Toggle(isOn: binding(calendar)) {
                        HStack(spacing: StandardSpacing.s) {
                            CategoryDot(calendar.colorHex)
                            Text(calendar.title)
                        }
                    }
                }
            } header: {
                Text(group.key.isEmpty ? "Other" : group.key).sectionText()
            }
        }
    }

    private func binding(_ calendar: CalendarInfo) -> Binding<Bool> {
        Binding {
            !app.preferences.planner.hiddenCalendarIDs.contains(calendar.id)
        } set: { used in
            if used {
                app.preferences.planner.hiddenCalendarIDs.remove(calendar.id)
            } else {
                app.preferences.planner.hiddenCalendarIDs.insert(calendar.id)
            }
            app.preferencesDidChange()
        }
    }

    private func groupBinding(_ calendars: [CalendarInfo]) -> Binding<Bool> {
        Binding {
            calendars.contains { !app.preferences.planner.hiddenCalendarIDs.contains($0.id) }
        } set: { used in
            let ids = Set(calendars.map(\.id))
            if used {
                app.preferences.planner.hiddenCalendarIDs.subtract(ids)
            } else {
                app.preferences.planner.hiddenCalendarIDs.formUnion(ids)
            }
            app.preferencesDidChange()
        }
    }
}

/// The calendar choice on its own screen (onboarding sheet and Settings).
struct CalendarChoiceView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var showsDone = false
    @State private var calendars: [CalendarInfo] = []

    var body: some View {
        Form {
            Section {
                Text("Choose the calendars that are about you, for example your own and School. Calendars you turn off stay in the Calendar app; STANDARD and Claude simply don't use them.")
                    .font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
            }
            if calendars.isEmpty {
                Section {
                    Text("No calendars yet. Connect Apple Calendar first.").foregroundStyle(StandardColor.textSecondary)
                }
            } else {
                CalendarChoiceSections(calendars: calendars)
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Your calendars")
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .onAppear { calendars = app.calendarProvider.calendars() }
    }
}
