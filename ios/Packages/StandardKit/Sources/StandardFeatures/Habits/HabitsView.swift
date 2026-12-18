import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

struct HabitsView: View {
    @Environment(AppModel.self) private var app
    @State private var editing: Habit?
    @State private var creating = false
    @State private var showArchived = false
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        let calendar = app.store.habits.calendar
        let today = calendar.startOfDay(for: Date())
        let week = (0..<7).map { DayMath.addDays($0 - 6, to: today, calendar: calendar) }
        let active = app.store.habits.habits()
        let archived = app.store.habits.habits(includeArchived: true).filter(\.isArchived)
        let progress = HabitDayProgress.compute(habits: active.map(\.snapshot), day: today, calendar: calendar)
        List {
            Section {
                HStack(spacing: StandardSpacing.m) {
                    ProgressRing(progress: progress.fraction, lineWidth: 5).frame(width: 56, height: 56)
                    VStack(alignment: .leading) {
                        Text("\(progress.done) of \(progress.due) today").font(StandardFont.headline)
                        Text("Tap a day to check it off.").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                    }
                }
                .padding(.vertical, StandardSpacing.xs)
            }
            if active.isEmpty {
                EmptyStateView(symbol: "circle.dashed", title: "No habits yet", message: "Small things, done often.", actionTitle: "New habit") { creating = true }
                    .listRowBackground(Color.clear)
            }
            ForEach(HabitRoutine.allCases, id: \.self) { routine in
                let habits = active.filter { $0.routine == routine }
                if !habits.isEmpty {
                    Section(routine.title) {
                        ForEach(habits) { habit in
                            HabitRow(habit: habit, week: week, calendar: calendar, error: $error)
                                .contentShape(Rectangle())
                                .onTapGesture { editing = habit }
                                .swipeActions {
                                    Button("Archive") { perform($error) { try app.store.habits.setArchived(habit, true) } }.tint(StandardColor.mutedGrey)
                                }
                        }
                    }
                }
            }
            if !archived.isEmpty {
                Section {
                    DisclosureGroup("Archived (\(archived.count))", isExpanded: $showArchived) {
                        ForEach(archived) { habit in
                            HStack {
                                Text(habit.name).foregroundStyle(StandardColor.textSecondary)
                                Spacer()
                                Button("Restore") { perform($error) { try app.store.habits.setArchived(habit, false) } }.font(StandardFont.footnote)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { editing = habit }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .navigationTitle("Habits")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { AddButton(label: "New habit") { creating = true } } }
        .sheet(isPresented: $creating) { HabitEditor(habit: nil) }
        .sheet(item: $editing) { HabitEditor(habit: $0) }
        .errorAlert($error)
    }
}

extension HabitRoutine {
    var title: String {
        switch self {
        case .morning: "Morning"
        case .evening: "Evening"
        case .anytime: "Anytime"
        }
    }
}

struct HabitRow: View {
    @Environment(AppModel.self) private var app
    let habit: Habit
    let week: [Date]
    let calendar: Calendar
    @Binding var error: String?

    var body: some View {
        let streak = app.store.habits.streak(for: habit)
        VStack(alignment: .leading, spacing: StandardSpacing.xs) {
            HStack {
                Image(systemName: habit.symbol).foregroundStyle(StandardColor.category(habit.colorHex)).frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(habit.name).font(StandardFont.body)
                    Text(habit.schedule.summary).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                }
                Spacer()
                if streak.current > 0 {
                    Label("\(streak.current) \(streak.unit == .weeks ? "wk" : "d")", systemImage: "flame")
                        .font(StandardFont.footnote.monospacedDigit()).foregroundStyle(StandardColor.textSecondary)
                        .accessibilityLabel("Streak \(streak.current) \(streak.unit == .weeks ? "weeks" : "days")")
                }
            }
            HStack(spacing: 6) {
                ForEach(week, id: \.self) { day in
                    let done = habit.isDone(on: day, calendar: calendar)
                    let scheduled = habit.schedule.isScheduled(on: day, calendar: calendar)
                    Button {
                        perform($error) { _ = try app.store.habits.toggle(habit, on: day) }
                        if !done { Haptics.success() } else { Haptics.selection() }
                    } label: {
                        VStack(spacing: 3) {
                            Text(day.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(StandardColor.textTertiary)
                            ZStack {
                                Circle().strokeBorder(scheduled ? StandardColor.separator : StandardColor.separator.opacity(0.4),
                                                      style: StrokeStyle(lineWidth: 1, dash: scheduled ? [] : [2, 2]))
                                if done { Circle().fill(StandardColor.category(habit.colorHex)).padding(3) }
                            }
                            .frame(width: 26, height: 26)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(day.formatted(date: .abbreviated, time: .omitted)), \(done ? "done" : "not done")")
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct HabitEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let habit: Habit?

    private enum ScheduleKind: String, CaseIterable { case daily, weekdays, perWeek }

    @State private var name = ""
    @State private var symbol = "circle.dashed"
    @State private var colorHex: String? = StandardColor.categoryPalette[1]
    @State private var scheduleKind: ScheduleKind = .daily
    @State private var weekdays: Set<Int> = [2, 3, 4, 5, 6]
    @State private var timesPerWeek = 3
    @State private var duration = 15
    @State private var routine: HabitRoutine = .anytime
    @State private var category = ""
    @State private var reminderOn = false
    @State private var reminderMinutes = 8 * 60
    @State private var loaded = false
    @State private var confirmDelete = false
    @State private var error: String?

    private static let symbols = ["circle.dashed", "drop", "figure.walk", "figure.run", "dumbbell", "book", "brain.head.profile", "bed.double",
                                  "leaf", "cup.and.saucer", "pills", "pencil", "music.note", "sun.max", "moon", "heart", "flame", "checkmark.seal"]

    private var schedule: HabitSchedule {
        switch scheduleKind {
        case .daily: .daily
        case .weekdays: .weekdays(weekdays.isEmpty ? [2] : weekdays)
        case .perWeek: .timesPerWeek(timesPerWeek)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name).font(StandardFont.headline)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: StandardSpacing.s) {
                        ForEach(Self.symbols, id: \.self) { name in
                            Button { symbol = name } label: {
                                Image(systemName: name).frame(width: 40, height: 40)
                                    .background(symbol == name ? StandardColor.surface : .clear, in: RoundedRectangle(cornerRadius: StandardRadius.small))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(name)
                            .accessibilityAddTraits(symbol == name ? .isSelected : [])
                        }
                    }
                    HStack {
                        ForEach(StandardColor.categoryPalette, id: \.self) { hex in
                            Button { colorHex = hex } label: {
                                Circle().fill(StandardColor.category(hex)).frame(width: 26, height: 26)
                                    .overlay(Circle().strokeBorder(StandardColor.textPrimary, lineWidth: colorHex == hex ? 2 : 0))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Section {
                    SegmentedPicker("Repeat", selection: $scheduleKind,
                                    options: [(.daily, "Every day"), (.weekdays, "On days"), (.perWeek, "Times a week")])
                    switch scheduleKind {
                    case .daily: EmptyView()
                    case .weekdays: WeekdayPicker(selection: $weekdays)
                    case .perWeek: Stepper("\(timesPerWeek)× a week", value: $timesPerWeek, in: 1...7)
                    }
                    Picker("Time of day", selection: $routine) {
                        ForEach(HabitRoutine.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Stepper("Calendar duration · \(duration) min", value: $duration, in: 1...240)
                    Text("The day planner reserves this much time when you add this habit to your calendar.")
                        .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                } header: { Text("Schedule").sectionText() }
                Section {
                    Toggle("Reminder", isOn: $reminderOn)
                    if reminderOn { MinutesTimePicker(title: "Time", minutes: $reminderMinutes) }
                    TextField("Category (optional)", text: $category)
                }
                if let habit {
                    Section {
                        Button(habit.isArchived ? "Restore habit" : "Archive habit") {
                            perform($error) { try app.store.habits.setArchived(habit, !habit.isArchived) }
                            dismiss()
                        }
                        Button("Delete habit and history", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(habit == nil ? "New habit" : "Habit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog("Delete this habit and all its check-ins?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let habit { perform($error) { try app.store.habits.delete(habit) } }
                    dismiss()
                }
            } message: {
                Text("Archiving keeps the history.")
            }
            .errorAlert($error)
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded, let habit else { loaded = true; return }
        loaded = true
        name = habit.name
        symbol = habit.symbol
        colorHex = habit.colorHex
        routine = habit.routine
        duration = app.preferences.planning.minutes(forHabit: habit.id)
        category = habit.category ?? ""
        if let minutes = habit.reminderMinutesAfterMidnight { reminderOn = true; reminderMinutes = minutes }
        switch habit.schedule {
        case .daily: scheduleKind = .daily
        case .weekdays(let days): scheduleKind = .weekdays; weekdays = days
        case .timesPerWeek(let n): scheduleKind = .perWeek; timesPerWeek = n
        }
    }

    private func save() {
        perform($error) {
            if let habit {
                habit.name = name
                habit.symbol = symbol
                habit.colorHex = colorHex
                habit.schedule = schedule
                habit.routine = routine
                habit.category = category.isEmpty ? nil : category
                habit.reminderMinutesAfterMidnight = reminderOn ? reminderMinutes : nil
                try app.store.habits.saveEdits(to: habit)
                app.preferences.updatePlanning { $0.habitMinutes[habit.id.uuidString] = duration }
            } else {
                let created = try app.store.habits.create(HabitDraft(name: name, schedule: schedule, routine: routine, category: category.isEmpty ? nil : category),
                                                symbol: symbol, colorHex: colorHex, reminderMinutesAfterMidnight: reminderOn ? reminderMinutes : nil)
                app.preferences.updatePlanning { $0.habitMinutes[created.id.uuidString] = duration }
            }
        }
        if reminderOn { Task { _ = await app.reminders.requestAuthorization() } }
        dismiss()
    }
}

/// Seven toggles in the user's week order (1 = Sunday … 7 = Saturday).
struct WeekdayPicker: View {
    @Binding var selection: Set<Int>

    var body: some View {
        let calendar = Calendar.current
        let symbols = calendar.veryShortWeekdaySymbols
        let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        HStack {
            ForEach(order, id: \.self) { weekday in
                let on = selection.contains(weekday)
                Button {
                    if on { selection.remove(weekday) } else { selection.insert(weekday) }
                } label: {
                    Text(symbols[weekday - 1]).font(StandardFont.callout.weight(.medium))
                        .frame(width: 36, height: 36)
                        .foregroundStyle(on ? StandardColor.background : StandardColor.textPrimary)
                        .background(on ? StandardColor.charcoal : StandardColor.surface, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(calendar.weekdaySymbols[weekday - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
    }
}
