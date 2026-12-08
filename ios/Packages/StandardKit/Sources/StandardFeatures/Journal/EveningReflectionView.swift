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
    @State private var answers = EveningReviewAnswers()
    @State private var other = ""
    @State private var gratitude = ["", "", ""]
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
        .onAppear { if review == nil { review = app.eveningReview() } }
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
                FlowLayout {
                    ForEach(freeTimeChoices(review), id: \.self) { title in
                        let selected = answers.freeTime.contains { EventClassifier.fold($0) == EventClassifier.fold(title) }
                        FilterChip(title, selected: selected) {
                            if selected { answers.removeFreeTime(title) } else { answers.addFreeTime(title) }
                        }
                    }
                }
                .padding(.vertical, 4)
                HStack {
                    TextField("Something else", text: $other)
                        .focused($otherFocused)
                        .submitLabel(.done)
                        .onSubmit(addOther)
                    Button("Add", action: addOther)
                        .disabled(other.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: { Text("In your free time").sectionText() } footer: {
                Text("Things you pick come up more often in the day planner.").font(StandardFont.footnote)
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
        let hours = Double(review.freeMinutes) / 60
        let free = review.freeMinutes < 60 ? "\(review.freeMinutes) min" : hours.formatted(.number.precision(.fractionLength(0...1))) + " h"
        return "\(review.kind.title) · \(free) free time"
    }

    /// Quick picks, then anything the user typed that is not one of them.
    private func freeTimeChoices(_ review: EveningReview) -> [String] {
        let picks = review.ideas.map(\.title)
        let own = answers.freeTime.filter { title in !picks.contains { EventClassifier.fold($0) == EventClassifier.fold(title) } }
        return picks + own
    }

    private func addOther() {
        answers.addFreeTime(other)
        other = ""
    }

    private func save() {
        guard let review else { return }
        var ok = true
        perform($error) {
            do { try app.saveEveningReflection(review, answers) } catch { ok = false; throw error }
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
