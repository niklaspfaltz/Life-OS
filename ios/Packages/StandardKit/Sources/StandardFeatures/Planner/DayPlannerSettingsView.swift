import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Settings → Planner → Day planner: the user's focus, the morning planner, active hours, what
/// calendar entries mean, and which ideas STANDARD suggests.
struct DayPlannerSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var addingRule = false
    @State private var addingIdea = false

    var body: some View {
        let profile = app.preferences.planning
        Form {
            Section {
                LifeFocusGrid()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } header: {
                Text("Your focus").sectionText()
            } footer: {
                Text("Up to three. Ideas of these kinds come first, with “Fits your focus” as the reason.")
                    .sectionText()
            }

            Section {
                MorningBriefingControls()
                NavigationLink("Bedtime helper") { BedtimeSettingsView() }
            } header: { Text("Start and end of day").sectionText() }

            Section {
                Toggle("Open in the morning", isOn: binding(\.morningPlanner))
                if profile.morningPlanner {
                    MinutesTimePicker(title: "Until", minutes: Binding(
                        get: { profile.morningPlannerUntil },
                        set: { value in app.preferences.updatePlanning { $0.morningPlannerUntil = min(max(value, 5 * 60), 23 * 60) } }))
                }
            } header: {
                Text("Morning").sectionText()
            } footer: {
                Text("The day planner opens the first time you use Life OS in the morning, once a day on one of your devices.")
                    .sectionText()
            }

            Section {
                MinutesTimePicker(title: "From", minutes: Binding(
                    get: { profile.activeHours.startMinutes },
                    set: { value in app.preferences.updatePlanning { $0.activeHours = ActiveHours(startMinutes: value, endMinutes: $0.activeHours.endMinutes) } }))
                MinutesTimePicker(title: "Until", minutes: Binding(
                    get: { profile.activeHours.endMinutes == 24 * 60 ? 24 * 60 - 1 : profile.activeHours.endMinutes },
                    set: { value in app.preferences.updatePlanning { $0.activeHours = ActiveHours(startMinutes: $0.activeHours.startMinutes, endMinutes: value) } }))
                Toggle("Suggest open tasks", isOn: binding(\.suggestTasks))
                if app.mail.hasAccounts {
                    Toggle("Suggest time for mail", isOn: binding(\.suggestMail))
                }
            } header: {
                Text("Free time").sectionText()
            } footer: {
                Text(app.mail.hasAccounts
                     ? "Free time and suggestions stay within these hours. Open tasks are suggested when they are overdue, due soon or important; mail when someone waits for your reply (worked out on this device; Claude sees mail only with Mail allowed in Settings → Claude)."
                     : "Free time and suggestions stay within these hours. Open tasks are suggested when they are overdue, due soon or important.")
                    .sectionText()
            }

            Section {
                if profile.rules.isEmpty {
                    Text("No rules yet. In the day planner, tap the label next to an entry to say what it means.")
                        .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                }
                ForEach(profile.rules.sorted { $0.createdAt < $1.createdAt }) { rule in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rule.summary)
                        Text("\(rule.category.title) · \(rule.origin == .claude ? "set by Claude" : "set by you")")
                            .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .swipeActions {
                        Button("Remove", role: .destructive) { app.preferences.updatePlanning { $0.removeRule(rule.id) } }
                    }
                }
                Button("Add rule") { addingRule = true }
            } header: {
                Text("Calendar entries").sectionText()
            } footer: {
                Text("Life OS guesses what entries mean from their titles and calendars: work and school take time, holidays and time off free the day. Rules say it for certain.")
                    .sectionText()
            }

            Section {
                ForEach(profile.customIdeas) { idea in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(idea.title)
                        Text("\(idea.detail) · \(idea.origin == .claude ? "from Claude" : "yours")")
                            .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .swipeActions {
                        Button("Remove", role: .destructive) { app.preferences.updatePlanning { $0.removeIdea(idea.id) } }
                    }
                }
                Button("Add idea") { addingIdea = true }
                NavigationLink("All ideas (\(profile.allIdeas.count))") { ActivityIdeasView() }
            } header: {
                Text("Ideas").sectionText()
            } footer: {
                Text("Your own ideas and Claude's come up more often than the built-in ones.")
                    .sectionText()
            }

            let disliked = profile.dislikedIdeas
            if !disliked.isEmpty {
                Section {
                    ForEach(disliked) { idea in
                        HStack {
                            Text(idea.title)
                            Spacer()
                            Button("Suggest again") { app.preferences.updatePlanning { $0.restoreInterest(idea.id) } }
                                .font(StandardFont.footnote.weight(.medium))
                                .foregroundStyle(StandardColor.accent)
                                .buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text("Not interested").sectionText()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Day planner")
        .sheet(isPresented: $addingRule) { AvailabilityRuleEditor() }
        .sheet(isPresented: $addingIdea) { ActivityIdeaEditor() }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<PlanningProfile, T>) -> Binding<T> {
        Binding(get: { app.preferences.planning[keyPath: keyPath] },
                set: { value in app.preferences.updatePlanning { $0[keyPath: keyPath] = value } })
    }
}

/// Every idea, built-in and own, with a switch to stop or resume suggesting it.
struct ActivityIdeasView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let profile = app.preferences.planning
        Form {
            ForEach(ActivityIdea.Category.allCases) { category in
                let ideas = profile.allIdeas.filter { $0.category == category }
                if !ideas.isEmpty {
                    Section {
                        ForEach(ideas) { idea in
                            Toggle(isOn: Binding(
                                get: { !app.preferences.planning.notInterested.contains(idea.id) },
                                set: { on in
                                    app.preferences.updatePlanning { profile in
                                        if on { profile.restoreInterest(idea.id) } else { profile.markNotInterested(idea.id) }
                                    }
                                })) {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(idea.title)
                                        Text(idea.detail).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                                    }
                                } icon: {
                                    Image(systemName: idea.symbol).foregroundStyle(StandardColor.accent)
                                }
                            }
                        }
                    } header: {
                        Text(category.title).sectionText()
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Ideas")
    }
}

/// A rule for what calendar entries mean, made by the user.
struct AvailabilityRuleEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var match: AvailabilityRule.Match = .title
    @State private var value = ""
    @State private var category: TimeCategory = .work
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Applies to", selection: $match) {
                        Text("Titles containing").tag(AvailabilityRule.Match.title)
                        Text("A whole calendar").tag(AvailabilityRule.Match.calendar)
                    }
                    TextField(match == .title ? "A word in the title, e.g. Schicht" : "The calendar's name, e.g. Schulferien", text: $value)
                        .autocorrectionDisabled()
                } footer: {
                    Text("Upper and lower case and accents do not matter.").sectionText()
                }
                Section {
                    Picker("Means", selection: $category) {
                        ForEach(TimeCategory.allCases) { category in
                            Label(category.title, systemImage: category.symbol).tag(category)
                        }
                    }
                }
                if let error {
                    Section { Text(error).font(StandardFont.footnote).foregroundStyle(StandardColor.warning) }
                }
            }
            .scrollContentBackground(.hidden)
            .standardScreen()
            .navigationTitle("New rule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: save).disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        do {
            try app.preferences.updatePlanning { try $0.setRule(match: match, value: value, category: category, origin: .user, now: Date()) }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// An idea of the user's own for free time.
struct ActivityIdeaEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var minutes = 30
    @State private var category: ActivityIdea.Category = .movement
    @State private var times: Set<ActivityIdea.TimeOfDay> = []
    @State private var freeDaysOnly = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. Climbing gym", text: $title)
                    Stepper("Takes \(ActivityIdea.duration(minutes))", value: $minutes, in: ActivityIdea.minutesRange, step: 5)
                    Picker("Kind", selection: $category) {
                        ForEach(ActivityIdea.Category.allCases) { category in
                            Label(category.title, systemImage: category.symbol).tag(category)
                        }
                    }
                }
                Section {
                    ForEach(ActivityIdea.TimeOfDay.allCases) { time in
                        Toggle(time.title, isOn: Binding(
                            get: { times.contains(time) },
                            set: { on in if on { times.insert(time) } else { times.remove(time) } }))
                    }
                    Toggle("Only on free days", isOn: $freeDaysOnly)
                } header: {
                    Text("When").sectionText()
                } footer: {
                    Text("No time of day chosen: any time. Free days are weekends, public holidays and time off.").sectionText()
                }
                if let error {
                    Section { Text(error).font(StandardFont.footnote).foregroundStyle(StandardColor.warning) }
                }
            }
            .scrollContentBackground(.hidden)
            .standardScreen()
            .navigationTitle("New idea")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", action: save).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        do {
            try app.preferences.updatePlanning {
                try $0.addIdea(title: title, minutes: minutes, category: category, times: Array(times), freeDaysOnly: freeDaysOnly, origin: .user)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
