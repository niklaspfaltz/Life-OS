import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Creates a task (`task == nil`) or edits one, including subtasks, repeat and reminder.
struct TaskEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    let task: TaskItem?
    var listID: UUID?
    /// Due date a new task starts with, e.g. today when created from the Today view.
    var defaultDue: Date?

    @State private var title = ""
    @State private var notes = ""
    @State private var due: Date?
    @State private var dueHasTime = false
    @State private var priority: TaskPriority = .none
    @State private var estimate: Int?
    @State private var selectedListID: UUID?
    @State private var tags: [String] = []
    @State private var recurrence: RecurrenceRule?
    @State private var reminder: Int?
    @State private var goalID: UUID?
    @State private var newSubtasks: [String] = []
    @State private var subtaskText = ""
    @State private var loaded = false
    @State private var confirmDelete = false
    @State private var error: String?

    init(task: TaskItem?, listID: UUID? = nil, defaultDue: Date? = nil) {
        self.task = task
        self.listID = listID
        self.defaultDue = defaultDue
    }

    var body: some View {
        let _ = app.store.changes.revision
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title, axis: .vertical)
                        .font(StandardFont.headline)
                        .accessibilityIdentifier("task.title")
                    TextField("Notes", text: $notes, axis: .vertical)
                        .lineLimit(2...8)
                }
                Section {
                    OptionalDateRow(title: "Due date", date: $due, includesTime: dueHasTime)
                    if due != nil {
                        Toggle("Time", isOn: $dueHasTime)
                        Picker("Reminder", selection: $reminder) {
                            Text("None").tag(Int?.none)
                            Text(dueHasTime ? "At due time" : "9:00 on the day").tag(Int?.some(0))
                            Text("15 minutes before").tag(Int?.some(15))
                            Text("1 hour before").tag(Int?.some(60))
                            Text("1 day before").tag(Int?.some(1440))
                        }
                    }
                    RecurrencePicker(rule: $recurrence)
                        .disabled(due == nil)
                } header: { Text("When").sectionText() }
                Section {
                    Picker("Priority", selection: $priority) {
                        ForEach(TaskPriority.allCases, id: \.self) { Text($0.name.capitalized).tag($0) }
                    }
                    Toggle("Estimate", isOn: Binding(get: { estimate != nil }, set: { estimate = $0 ? (estimate ?? 30) : nil }))
                    if let minutes = estimate {
                        Stepper("\(minutes) min", value: Binding(get: { minutes }, set: { estimate = $0 }), in: 5...480, step: 5)
                    }
                    Picker("List", selection: $selectedListID) {
                        Text("Inbox").tag(UUID?.none)
                        ForEach(app.store.tasks.lists()) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    Picker("Goal", selection: $goalID) {
                        Text("None").tag(UUID?.none)
                        ForEach(app.store.goals.activeGoals()) { Text($0.title).tag(UUID?.some($0.id)) }
                    }
                    TagField(tags: $tags)
                } header: { Text("Details").sectionText() }
                Section {
                    if let task {
                        ForEach(task.sortedSubtasks) { subtask in
                            HStack {
                                CompletionCheck(isOn: subtask.isCompleted) { perform($error) { try app.store.tasks.toggleSubtask(subtask) } }
                                Text(subtask.title).strikethrough(subtask.isCompleted)
                            }
                        }
                        .onDelete { offsets in
                            let subtasks = task.sortedSubtasks
                            perform($error) { for index in offsets { try app.store.tasks.deleteSubtask(subtasks[index]) } }
                        }
                    } else {
                        ForEach(newSubtasks.indices, id: \.self) { index in Text(newSubtasks[index]) }
                            .onDelete { newSubtasks.remove(atOffsets: $0) }
                    }
                    HStack {
                        TextField("Add subtask", text: $subtaskText).onSubmit(addSubtask)
                        Button("Add", action: addSubtask).disabled(subtaskText.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: { Text("Subtasks").sectionText() }
                if task != nil {
                    Section {
                        Button("Delete task", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(task == nil ? "New task" : "Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog("Delete this task?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let task { perform($error) { try app.store.tasks.delete(task) } }
                    dismiss()
                }
            }
            .errorAlert($error)
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        selectedListID = listID
        guard let task else {
            due = defaultDue
            return
        }
        title = task.title
        notes = task.notes
        due = task.dueDate
        dueHasTime = task.dueHasTime
        priority = task.priority
        estimate = task.estimatedMinutes
        selectedListID = task.list?.id
        tags = task.tags
        recurrence = task.recurrence
        reminder = task.reminderOffsetMinutes
        goalID = task.goal?.id
    }

    private func addSubtask() {
        let text = subtaskText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if let task {
            perform($error) { try app.store.tasks.addSubtask(text, to: task) }
        } else {
            newSubtasks.append(text)
        }
        subtaskText = ""
    }

    private func save() {
        let list = app.store.tasks.lists().first { $0.id == selectedListID }
        let goal = goalID.flatMap { app.store.goals.goal(id: $0) }
        var dueDate = due
        if let value = dueDate, !dueHasTime { dueDate = app.store.tasks.calendar.startOfDay(for: value) }
        var failed = false
        perform($error) {
            do {
                if let task {
                    task.title = title
                    task.notes = notes
                    task.dueDate = dueDate
                    task.dueHasTime = dueHasTime
                    task.priority = priority
                    task.estimatedMinutes = estimate
                    task.list = list
                    task.tags = tags
                    task.recurrence = dueDate == nil ? nil : recurrence
                    task.reminderOffsetMinutes = dueDate == nil ? nil : reminder
                    task.goal = goal
                    try app.store.tasks.saveEdits(to: task)
                } else {
                    let draft = TaskDraft(title: title, notes: notes.isEmpty ? nil : notes, dueDate: dueDate, dueHasTime: dueHasTime,
                                          priority: priority, estimatedMinutes: estimate, listName: list?.name, tags: tags)
                    _ = try app.store.tasks.create(draft, recurrence: dueDate == nil ? nil : recurrence, goal: goal, subtasks: newSubtasks,
                                                   reminderOffsetMinutes: dueDate == nil ? nil : reminder)
                }
            } catch {
                failed = true
                throw error
            }
        }
        if !failed { dismiss() }
    }
}
