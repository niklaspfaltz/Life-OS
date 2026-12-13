import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Log free time, or change or delete an entry. Time logged for an activity on a day it
/// already has is added to that entry.
struct FreeTimeEntrySheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// The entry to change; nil logs new time.
    let entry: FreeTimeEntry?

    @State private var dayOffset = 0
    @State private var activity = ""
    @State private var hours = 0
    @State private var minutes = 30
    @State private var confirmingDelete = false
    @State private var error: String?

    var body: some View {
        let calendar = app.store.freeTime.calendar
        NavigationStack {
            Form {
                Section {
                    TextField("Activity", text: $activity, prompt: Text("What did you do?"))
                        .textInputAutocapitalization(.sentences)
                        .accessibilityIdentifier("freeTime.activity")
                    let recent = recentActivities(calendar: calendar)
                    if !recent.isEmpty {
                        FlowLayout {
                            ForEach(recent, id: \.self) { title in
                                FilterChip(title, selected: FreeTimeLog.key(title) == FreeTimeLog.key(activity)) { activity = title }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section {
                    if let entry {
                        LabeledContent("Day", value: entry.day.formatted(.dateTime.weekday(.wide).day().month()))
                    } else {
                        Picker("Day", selection: $dayOffset) {
                            Text("Today").tag(0)
                            Text("Yesterday").tag(1)
                            ForEach(2..<7, id: \.self) { back in
                                Text(DayMath.addDays(-back, to: Date(), calendar: calendar).formatted(.dateTime.weekday(.wide).day().month()))
                                    .tag(back)
                            }
                        }
                    }
                    HStack {
                        Picker("Hours", selection: $hours) { ForEach(0..<24, id: \.self) { Text("\($0) h").tag($0) } }
                            .pickerStyle(.wheel)
                        Picker("Minutes", selection: $minutes) {
                            ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { Text("\($0) min").tag($0) }
                        }
                        .pickerStyle(.wheel)
                    }
                    .frame(height: 140)
                } footer: {
                    Text(entry == nil ? "If you logged this activity that day already, the time is added to it."
                         : "Renamed to another activity of that day, the two become one entry.")
                        .sectionText()
                }
                if entry != nil {
                    Button("Delete entry", role: .destructive) { confirmingDelete = true }
                }
            }
            .navigationTitle(entry == nil ? "Log free time" : "Edit free time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(calendar: calendar) }
                        .disabled(activity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hours * 60 + minutes == 0)
                        .accessibilityIdentifier("freeTime.save")
                }
            }
            .confirmationDialog("Delete this entry?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    guard let entry else { return }
                    var ok = true
                    perform($error) { do { try app.store.freeTime.delete(entry) } catch { ok = false; throw error } }
                    if ok { dismiss() }
                }
            }
            .errorAlert($error)
            .onAppear {
                guard let entry else { return }
                activity = entry.activity
                hours = entry.minutes / 60
                minutes = (entry.minutes % 60) / 5 * 5
            }
        }
    }

    private func recentActivities(calendar: Calendar) -> [String] {
        let start = DayMath.addDays(-28, to: calendar.startOfDay(for: Date()), calendar: calendar)
        let entries = app.store.freeTime.entries(in: DateInterval(start: start, end: .distantFuture)).map(\.snapshot)
        return FreeTimeLog.recentActivities(entries)
    }

    private func save(calendar: Calendar) {
        let total = hours * 60 + minutes
        var ok = true
        perform($error) {
            do {
                if let entry {
                    try app.store.freeTime.edit(entry, activity: activity, minutes: total)
                } else {
                    try app.store.freeTime.add(activity, minutes: total, on: DayMath.addDays(-dayOffset, to: Date(), calendar: calendar))
                }
            } catch {
                ok = false
                throw error
            }
        }
        if ok { dismiss() }
    }
}
