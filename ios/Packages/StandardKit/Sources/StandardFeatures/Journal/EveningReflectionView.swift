import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// The evening reflection: what happened to today's plan, the habits due today, what the user
/// did with their free time, the highlight, what to change, mood and gratitude. Saving writes
/// the day's evening entry and ticks off what was done. Opens by itself after the evening
/// journal time (Settings → Journal), from the Journal tab, Home or a notification.
struct EveningReflectionView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var review: EveningReview?
    /// Calendar, focus and free time of the day, worked out when the reflection opened.
    @State private var overview: FreeTimeDayOverview?
    @State private var taskTime: [UUID: TimeInterval] = [:]
    @State private var answers = EveningReviewAnswers()
    @State private var other = ""
    @State private var gratitude = ["", "", ""]
    /// Free time already logged for the day when the reflection opened (`FreeTimeLog.key`).
    @State private var prefilled: Set<String> = []
    @State private var error: String?
    @FocusState private var otherFocused: Bool

    var body: some View {
        NavigationStack {
            Group {
                if !app.journalLock.isOpen {
                    JournalLockedView()
                } else if let review {
                    form(review)
                } else {
                    LoadingStateView()
                }
            }
            .navigationTitle(EveningReviewComposer.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(review == nil || answers.isEmpty || !app.journalLock.isOpen)
                }
            }
            .errorAlert($error)
        }
        .onAppear(perform: load)
        .task {
            await app.recoverTodayTravel()
            if let review { overview = app.freeTimeOverview(for: review.day) }
        }
        .onChange(of: app.recentSleep) { _, _ in
            if let review { overview = app.freeTimeOverview(for: review.day) }
        }
        .onChange(of: app.transit.states) { _, _ in
            if let review { overview = app.freeTimeOverview(for: review.day) }
        }
    }

    private func form(_ review: EveningReview) -> some View {
        let theme = JournalTheme(app.preferences.journalStyle)
        return Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(review.day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(theme.titleFont)
                        .foregroundStyle(theme.ink)
                    Text(summary(review)).font(theme.font(.callout)).foregroundStyle(theme.secondaryInk)
                }
                .padding(.vertical, 4)
                TextField("Highlight", text: $answers.highlight,
                          prompt: Text("What was the best part of today?").foregroundStyle(theme.secondaryInk), axis: .vertical)
                    .font(theme.font())
                    .lineSpacing(theme.lineSpacing)
                    .foregroundStyle(theme.ink)
                    .lineLimit(3...)
            }
            .listRowBackground(JournalPaper(theme: theme))
            .environment(\.colorScheme, theme.prefersDarkControls ? .dark : colorScheme)

            Section {
                Picker("How productive did today feel?", selection: $answers.productivity) {
                    Text("Skip").tag(Int?.none)
                    ForEach(1...5, id: \.self) { score in Text("\(score) / 5").tag(Optional(score)) }
                }
            } footer: {
                Text("Your own rating, from 1 (very little) to 5 (very productive).").sectionText()
            }

            if let plan = app.bedtimeForTomorrow() {
                Section {
                    Text(plan.summary)
                    BedtimeReminderControls()
                } header: { Text("Bedtime helper").sectionText() }
            }

            if !taskTime.isEmpty {
                Section {
                    ForEach(taskTime.keys.sorted(by: { taskTime[$0, default: 0] > taskTime[$1, default: 0] }), id: \.self) { id in
                        LabeledContent(app.store.tasks.task(id: id)?.title ?? "Task",
                                       value: DurationText.hoursMinutes(taskTime[id, default: 0]))
                    }
                } header: { Text("Tracked focus by task").sectionText() }
            }

            if !review.plan.isEmpty {
                Section {
                    ForEach(review.plan) { item in planRow(item) }
                } header: { Text("Your plan").sectionText() } footer: {
                    Text("Tasks you mark done are completed.").font(StandardFont.footnote)
                }
            }

            if !review.habits.isEmpty {
                Section {
                    ForEach(review.habits) { habit in
                        if habit.isDone {
                            Label(habit.name, systemImage: "checkmark.circle.fill").foregroundStyle(StandardColor.textSecondary)
                        } else {
                            Toggle(habit.name, isOn: Binding(
                                get: { answers.habitsDone.contains(habit.id) },
                                set: { if $0 { answers.habitsDone.insert(habit.id) } else { answers.habitsDone.remove(habit.id) } }))
                        }
                    }
                } header: { Text("Habits today").sectionText() }
            }

            Section {
                if let overview { FreeTimeDaySplit(overview: overview, loggedMinutes: answers.freeTimeTotal) }
                FlowLayout {
                    ForEach(freeTimeChoices(review), id: \.self) { title in
                        let selected = answers.freeTime.contains { FreeTimeLog.key($0) == FreeTimeLog.key(title) }
                        FilterChip(title, selected: selected) {
                            if selected { answers.removeFreeTime(title) } else { answers.addFreeTime(title) }
                        }
                    }
                }
                .padding(.vertical, 4)
                ForEach(answers.freeTime, id: \.self) { activity in freeTimeRow(activity) }
                HStack {
                    TextField("Something else", text: $other)
                        .focused($otherFocused)
                        .submitLabel(.done)
                        .onSubmit(addOther)
                    Button("Add", action: addOther)
                        .disabled(other.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: { Text("In your free time").sectionText() } footer: {
                Text(freeTimeFooter).font(StandardFont.footnote)
            }

            Section {
                TextField("Change", text: $answers.change, prompt: Text("What would you do differently tomorrow?"), axis: .vertical)
                    .lineLimit(2...5)
            } header: { Text("Tomorrow").sectionText() }

            Section { MoodPicker(mood: $answers.mood) } header: { Text("Mood").sectionText() }

            Section {
                ForEach(gratitude.indices, id: \.self) { index in
                    TextField("\(index + 1).", text: $gratitude[index])
                }
            } header: { Text("Grateful for").sectionText() }
        }
        .onChange(of: gratitude) { _, value in answers.gratitude = value }
    }

    /// An activity the user picked, with how long they did it.
    private func freeTimeRow(_ activity: String) -> some View {
        let minutes = answers.freeTimeMinutes(for: activity)
        return HStack(spacing: StandardSpacing.s) {
            Text(activity).lineLimit(2)
            Spacer(minLength: StandardSpacing.xs)
            Text(FreeTimeLog.duration(minutes))
                .monospacedDigit()
                .foregroundStyle(StandardColor.textSecondary)
            Stepper("How long: \(activity)",
                    onIncrement: { answers.setFreeTimeMinutes(FreeTimeLog.step(minutes, up: true), for: activity) },
                    onDecrement: { answers.setFreeTimeMinutes(FreeTimeLog.step(minutes, up: false), for: activity) })
                .labelsHidden()
                .accessibilityValue(FreeTimeLog.duration(minutes))
        }
    }

    private var freeTimeFooter: String {
        let total = answers.freeTimeTotal
        let together = total > 0 && answers.freeTime.count > 1 ? "Together \(FreeTimeLog.duration(total)). " : ""
        return together + "Say how long; the week is under Free time. Things you pick come up more often in the day planner."
    }

    private func planRow(_ item: EveningReview.PlanItem) -> some View {
        let done = answers.done.contains(item.id) || (item.isDone && !answers.notDone.contains(item.id))
        let notDone = answers.notDone.contains(item.id)
        return HStack(spacing: StandardSpacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).strikethrough(done, color: StandardColor.textTertiary)
                Text("\(item.interval.start.formatted(date: .omitted, time: .shortened)) – \(item.interval.end.formatted(date: .omitted, time: .shortened))")
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.textSecondary)
            }
            Spacer()
            if item.isDone {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(StandardColor.positive).accessibilityLabel("Done")
            } else {
                answerButton("checkmark", label: "Done", selected: done, tint: StandardColor.positive) {
                    answers.notDone.remove(item.id)
                    if done { answers.done.remove(item.id) } else { answers.done.insert(item.id) }
                }
                answerButton("xmark", label: "Not done", selected: notDone, tint: StandardColor.warning) {
                    answers.done.remove(item.id)
                    if notDone { answers.notDone.remove(item.id) } else { answers.notDone.insert(item.id) }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func answerButton(_ symbol: String, label: String, selected: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(selected ? StandardColor.background : StandardColor.textSecondary)
                .frame(width: 44, height: 44)
                .background(selected ? tint : StandardColor.surface, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func summary(_ review: EveningReview) -> String {
        // Focus sessions are not free time: the day's split counts them apart.
        let minutes = overview?.freeMinutes ?? review.freeMinutes
        let hours = Double(minutes) / 60
        let free = minutes < 60 ? "\(minutes) min" : hours.formatted(.number.precision(.fractionLength(0...1))) + " h"
        return "\(review.kind.title) · \(free) free time"
    }

    /// Quick picks, then anything the user typed that is not one of them.
    private func freeTimeChoices(_ review: EveningReview) -> [String] {
        let picks = review.ideas.map(\.title)
        let own = answers.freeTime.filter { title in !picks.contains { FreeTimeLog.key($0) == FreeTimeLog.key(title) } }
        return picks + own
    }

    /// Builds the review once and starts with the free time already logged for the day.
    private func load() {
        guard review == nil else { return }
        let built = app.eveningReview()
        let logged = app.store.freeTime.entries(on: built.day).map(\.snapshot)
        answers.prefillFreeTime(logged)
        prefilled = Set(logged.map { FreeTimeLog.key($0.activity) })
        overview = app.freeTimeOverview(for: built.day)
        let range = DayMath.dayInterval(containing: built.day, calendar: app.store.tasks.calendar)
        for session in app.store.focus.sessions(in: range) where session.startedAt >= range.start {
            if let id = session.taskID, session.focusedSeconds > 0 {
                taskTime[id, default: 0] += session.focusedSeconds
            }
        }
        review = built
    }

    private func addOther() {
        do {
            _ = try FreeTimeLog.validatedActivity(other)
            answers.addFreeTime(other)
            other = ""
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save() {
        guard let review else { return }
        var ok = true
        perform($error) {
            do { try app.saveEveningReflection(review, answers, freeTimePrefilled: prefilled) } catch { ok = false; throw error }
        }
        if ok { dismiss() }
    }
}

/// Five moods as buttons; tap the chosen one again to clear it.
struct MoodPicker: View {
    @Binding var mood: Mood?

    var body: some View {
        HStack {
            ForEach(Mood.allCases, id: \.self) { value in
                Button { mood = mood == value ? nil : value } label: {
                    VStack(spacing: 4) {
                        Image(systemName: value.symbol).font(.title3)
                        Text(value.label).font(StandardFont.caption)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(mood == value ? StandardColor.textPrimary : StandardColor.textTertiary)
                    .background(mood == value ? StandardColor.surface : .clear, in: RoundedRectangle(cornerRadius: StandardRadius.small))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(mood == value ? .isSelected : [])
            }
        }
    }
}
