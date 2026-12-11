import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

struct GoalsView: View {
    @Environment(AppModel.self) private var app
    @State private var horizon: GoalHorizon?
    @State private var creating = false
    @State private var template: GoalTemplate?
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        let all = app.store.goals.goals().filter { horizon == nil || $0.horizon == horizon }
        let active = all.filter { $0.completedAt == nil }
        let done = all.filter { $0.completedAt != nil }
        let archived = app.store.goals.goals(includeArchived: true).filter { $0.isArchived && (horizon == nil || $0.horizon == horizon) }
        List {
            Section {
                Picker("Horizon", selection: $horizon) {
                    Text("All").tag(GoalHorizon?.none)
                    Text("Short term").tag(GoalHorizon?.some(.short))
                    Text("Long term").tag(GoalHorizon?.some(.long))
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            QuickGoalSection(error: $error) { template = $0 }
            if active.isEmpty {
                EmptyStateView(symbol: "flag", title: "No active goals", message: "Set a direction, break it into milestones, link tasks.",
                               actionTitle: "New goal") { creating = true }
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(active) { goal in NavigationLink { GoalDetail(goal: goal) } label: { GoalRow(goal: goal) } }
                } header: { Text("Active").sectionText() }
            }
            if !done.isEmpty {
                Section {
                    ForEach(done) { goal in NavigationLink { GoalDetail(goal: goal) } label: { GoalRow(goal: goal) } }
                } header: { Text("Completed").sectionText() }
            }
            if !archived.isEmpty {
                Section {
                    ForEach(archived) { goal in NavigationLink { GoalDetail(goal: goal) } label: { GoalRow(goal: goal) } }
                } header: { Text("Archived").sectionText() }
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .navigationTitle("Goals")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { AddButton(label: "New goal") { creating = true } } }
        .sheet(isPresented: $creating) { GoalEditor(goal: nil) }
        .sheet(item: $template) { GoalEditor(goal: nil, template: $0) }
        .errorAlert($error)
    }
}

extension GoalSnapshot.Pace {
    var title: String {
        switch self {
        case .completed: "Completed"
        case .noDeadline: "No deadline"
        case .onTrack: "On track"
        case .behind: "Behind"
        case .pastDeadline: "Past deadline"
        }
    }

    var color: Color {
        switch self {
        case .completed, .onTrack: StandardColor.positive
        case .behind: StandardColor.warning
        case .pastDeadline: StandardColor.destructive
        case .noDeadline: StandardColor.textSecondary
        }
    }
}

struct GoalRow: View {
    let goal: Goal

    var body: some View {
        let snapshot = goal.snapshot
        let pace = snapshot.pace(now: Date())
        HStack(spacing: StandardSpacing.s) {
            ProgressRing(progress: snapshot.progress, lineWidth: 3).frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(goal.title).font(StandardFont.body)
                HStack(spacing: StandardSpacing.xs) {
                    Text(pace.title).foregroundStyle(pace.color)
                    if let deadline = goal.deadline { Text("· \(deadline.formatted(date: .abbreviated, time: .omitted))") }
                }
                .font(StandardFont.caption)
                .foregroundStyle(StandardColor.textSecondary)
            }
            Spacer()
            Text("\(Int((snapshot.progress * 100).rounded()))%").font(StandardFont.footnote.monospacedDigit()).foregroundStyle(StandardColor.textSecondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

struct GoalDetail: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let goal: Goal
    @State private var editing = false
    @State private var newMilestone = ""
    @State private var checkInProgress = 0.0
    @State private var checkInNote = ""
    @State private var linkingTask = false
    @State private var confirmDelete = false
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        let snapshot = goal.snapshot
        let pace = snapshot.pace(now: Date())
        List {
            Section {
                HStack(spacing: StandardSpacing.l) {
                    ZStack {
                        ProgressRing(progress: snapshot.progress, lineWidth: 6)
                        Text("\(Int((snapshot.progress * 100).rounded()))%").font(StandardFont.metric)
                    }
                    .frame(width: 96, height: 96)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(goal.title).font(StandardFont.title)
                        Text(pace.title).font(StandardFont.footnote).foregroundStyle(pace.color)
                        if let deadline = goal.deadline {
                            Text("Due \(deadline.formatted(date: .long, time: .omitted))").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                        }
                        Text("Progress from \(goal.progressMode.title.lowercased())").font(StandardFont.caption).foregroundStyle(StandardColor.textTertiary)
                    }
                }
                .padding(.vertical, StandardSpacing.xs)
                if !goal.details.isEmpty { Text(goal.details).foregroundStyle(StandardColor.textSecondary) }
            }
            Section {
                ForEach(goal.sortedMilestones) { milestone in
                    HStack {
                        CompletionCheck(isOn: milestone.isCompleted) { perform($error) { try app.store.goals.toggleMilestone(milestone) } }
                        VStack(alignment: .leading) {
                            Text(milestone.title).strikethrough(milestone.isCompleted)
                            if let due = milestone.dueDate {
                                Text(due.formatted(date: .abbreviated, time: .omitted)).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    let milestones = goal.sortedMilestones
                    perform($error) { for index in offsets { try app.store.goals.deleteMilestone(milestones[index]) } }
                }
                HStack {
                    TextField("Add milestone", text: $newMilestone)
                    Button("Add") {
                        let title = newMilestone.trimmingCharacters(in: .whitespaces)
                        guard !title.isEmpty else { return }
                        perform($error) { try app.store.goals.addMilestone(title, due: nil, to: goal) }
                        newMilestone = ""
                    }
                }
            } header: { Text("Milestones").sectionText() }
            Section {
                ForEach((goal.tasks ?? []).sorted { !$0.isCompleted && $1.isCompleted }) { task in
                    TaskRow(task: task, error: $error)
                }
                Button("Link a task", systemImage: "link") { linkingTask = true }
            } header: { Text("Linked tasks").sectionText() }
            Section {
                if goal.progressMode == .manual {
                    VStack(alignment: .leading) {
                        Text("Progress: \(Int((checkInProgress * 100).rounded()))%").font(StandardFont.footnote)
                        Slider(value: $checkInProgress, in: 0...1, step: 0.05)
                    }
                }
                TextField("How is it going?", text: $checkInNote, axis: .vertical)
                Button("Save check-in") {
                    perform($error) {
                        try app.store.goals.checkIn(goal, progress: goal.progressMode == .manual ? checkInProgress : nil, note: checkInNote)
                    }
                    checkInNote = ""
                }
                .disabled(checkInNote.trimmingCharacters(in: .whitespaces).isEmpty && goal.progressMode != .manual)
                ForEach((goal.checkIns ?? []).sorted { $0.date > $1.date }.prefix(10)) { checkIn in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(checkIn.date.formatted(date: .abbreviated, time: .omitted)) · \(Int((checkIn.progress * 100).rounded()))%")
                            .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                        if !checkIn.note.isEmpty { Text(checkIn.note).font(StandardFont.callout) }
                    }
                }
            } header: { Text("Check-ins").sectionText() }
            Section {
                Button(goal.completedAt == nil ? "Mark goal complete" : "Reopen goal") {
                    perform($error) { try app.store.goals.setCompleted(goal, goal.completedAt == nil) }
                }
                Button(goal.isArchived ? "Unarchive" : "Archive") {
                    perform($error) { try app.store.goals.setArchived(goal, !goal.isArchived) }
                }
                Button("Delete goal", role: .destructive) { confirmDelete = true }
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Edit") { editing = true } } }
        .sheet(isPresented: $editing) { GoalEditor(goal: goal) }
        .sheet(isPresented: $linkingTask) { TaskLinkPicker(goal: goal) }
        .confirmationDialog("Delete this goal? Linked tasks are kept.", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                perform($error) { try app.store.goals.delete(goal) }
                dismiss()
            }
        }
        .onAppear { checkInProgress = goal.manualProgress }
        .errorAlert($error)
    }
}

extension GoalProgressMode {
    var title: String {
        switch self {
        case .milestones: "Milestones"
        case .tasks: "Linked tasks"
        case .manual: "Manual check-ins"
        }
    }
}

/// Picks open tasks to link to a goal.
struct TaskLinkPicker: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let goal: Goal
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List(app.store.tasks.openTasks().filter { $0.goal?.id != goal.id }) { task in
                Button(task.title) {
                    perform($error) { try app.store.goals.link(task, to: goal) }
                    dismiss()
                }
            }
            .overlay {
                if app.store.tasks.openTasks().isEmpty { EmptyStateView(symbol: "checklist", title: "No open tasks", message: "Create a task first.") }
            }
            .navigationTitle("Link a task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .errorAlert($error)
        }
    }
}

struct GoalEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let goal: Goal?
    /// Prefills a new goal; ignored when editing.
    var template: GoalTemplate? = nil

    @State private var title = ""
    @State private var details = ""
    @State private var horizon: GoalHorizon = .short
    @State private var deadline: Date?
    @State private var category = ""
    @State private var mode: GoalProgressMode = .milestones
    @State private var milestones: [String] = []
    @State private var milestoneText = ""
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Goal", text: $title).font(StandardFont.headline)
                    TextField("Why it matters", text: $details, axis: .vertical).lineLimit(2...6)
                    Picker("Horizon", selection: $horizon) {
                        Text("Short term").tag(GoalHorizon.short)
                        Text("Long term").tag(GoalHorizon.long)
                    }
                    OptionalDateRow(title: "Deadline", date: $deadline)
                    TextField("Category (optional)", text: $category)
                }
                Section {
                    Picker("Measure progress by", selection: $mode) {
                        ForEach(GoalProgressMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                if goal == nil {
                    Section {
                        ForEach(milestones.indices, id: \.self) { Text(milestones[$0]) }
                            .onDelete { milestones.remove(atOffsets: $0) }
                        HStack {
                            TextField("Add milestone", text: $milestoneText)
                            Button("Add") {
                                let text = milestoneText.trimmingCharacters(in: .whitespaces)
                                if !text.isEmpty { milestones.append(text) }
                                milestoneText = ""
                            }
                        }
                    } header: { Text("Milestones").sectionText() }
                }
            }
            .navigationTitle(goal == nil ? "New goal" : "Edit goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .errorAlert($error)
            .onAppear {
                guard !loaded else { return }
                loaded = true
                guard let goal else {
                    if let template {
                        title = template.title
                        horizon = template.horizon
                        milestones = template.milestones
                    }
                    return
                }
                title = goal.title
                details = goal.details
                horizon = goal.horizon
                deadline = goal.deadline
                category = goal.category ?? ""
                mode = goal.progressMode
            }
        }
    }

    private func save() {
        perform($error) {
            if let goal {
                goal.title = title
                goal.details = details
                goal.horizon = horizon
                goal.deadline = deadline
                goal.category = category.isEmpty ? nil : category
                goal.progressMode = mode
                try app.store.goals.saveEdits(to: goal)
            } else {
                _ = try app.store.goals.create(GoalDraft(title: title, details: details.isEmpty ? nil : details, horizon: horizon,
                                                         deadline: deadline, milestones: milestones),
                                               category: category.isEmpty ? nil : category, progressMode: mode)
            }
        }
        dismiss()
    }
}
