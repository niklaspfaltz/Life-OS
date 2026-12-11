import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

struct TasksView: View {
    @Environment(AppModel.self) private var app
    @State private var view: TaskView = .today
    @State private var search = ""
    @State private var listID: UUID?
    @State private var tag: String?
    @State private var sort: TaskSort = .smart
    @State private var editing: TaskItem?
    @State private var creating = false
    @State private var showingLists = false
    @State private var creatingList = false
    @State private var pendingDelete: TaskItem?
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        let query = TaskQuery(view: view, searchText: search, tags: tag.map { [$0] } ?? [], listID: listID, sort: sort)
        let tasks = app.store.tasks.tasks(matching: query)
        List {
            Section {
                Picker("View", selection: $view) {
                    ForEach(TaskView.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                if listID != nil || tag != nil {
                    HStack {
                        if let listID, let list = app.store.tasks.lists().first(where: { $0.id == listID }) { TagChip(list.name) }
                        if let tag { TagChip("#\(tag)") }
                        Spacer()
                        Button("Clear filters") { listID = nil; tag = nil }.font(StandardFont.footnote)
                    }
                }
            }
            if tasks.isEmpty {
                EmptyStateView(symbol: "checklist", title: view.emptyTitle, message: view.emptyMessage, actionTitle: "New task") { creating = true }
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(tasks) { task in
                        TaskRow(task: task, error: $error)
                            .contentShape(Rectangle())
                            .onTapGesture { editing = task }
                            .swipeActions(edge: .leading) {
                                Button(task.isCompleted ? "Reopen" : "Complete") {
                                    perform($error) { _ = try app.store.tasks.setCompleted(task, !task.isCompleted) }
                                }
                                .tint(StandardColor.positive)
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", role: .destructive) { pendingDelete = task }
                                if !task.isCompleted {
                                    Button("Tomorrow") { moveToTomorrow(task) }.tint(StandardColor.informative)
                                }
                            }
                    }
                } footer: {
                    if view == .today, tasks.contains(where: { !$0.isCompleted }) {
                        Button("Move unfinished to tomorrow") {
                            perform($error) {
                                let calendar = app.store.tasks.calendar
                                let today = calendar.startOfDay(for: Date())
                                _ = try app.store.tasks.rescheduleUnfinished(from: today, to: DayMath.addDays(1, to: today, calendar: calendar))
                            }
                        }
                        .font(StandardFont.footnote.weight(.medium))
                        .frame(minHeight: 44)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .searchable(text: $search, prompt: "Search tasks")
        .navigationTitle("Tasks")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { filterMenu }
            ToolbarItem(placement: .topBarTrailing) { AddButton(label: "New task") { creating = true } }
        }
        // A task created while looking at Today is due today, so it does not vanish from the view.
        .sheet(isPresented: $creating) {
            TaskEditor(task: nil, listID: listID, defaultDue: view == .today ? Calendar.current.startOfDay(for: Date()) : nil)
        }
        .sheet(item: $editing) { TaskEditor(task: $0) }
        .sheet(isPresented: $showingLists) { TaskListsView() }
        .sheet(isPresented: $creatingList) { NewListSheet { listID = $0.id } }
        .confirmationDialog("Delete this task?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let task = pendingDelete { perform($error) { try app.store.tasks.delete(task) } }
                pendingDelete = nil
            }
        } message: {
            Text(pendingDelete?.title ?? "")
        }
        .errorAlert($error)
    }

    private var filterMenu: some View {
        Menu {
            Picker("Sort", selection: $sort) {
                ForEach(TaskSort.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Menu("List") {
                Button("All lists") { listID = nil }
                ForEach(app.store.tasks.lists()) { list in
                    Button(list.name) { listID = list.id }
                }
            }
            let tags = app.store.tasks.allTags()
            if !tags.isEmpty {
                Menu("Tag") {
                    Button("Any tag") { tag = nil }
                    ForEach(tags, id: \.self) { name in Button("#\(name)") { tag = name } }
                }
            }
            Divider()
            Button("New list", systemImage: "plus.rectangle.on.rectangle") { creatingList = true }
            Button("Manage lists", systemImage: "list.bullet") { showingLists = true }
        } label: {
            Image(systemName: "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel("Filter and sort")
    }

    private func moveToTomorrow(_ task: TaskItem) {
        let calendar = app.store.tasks.calendar
        let tomorrow = DayMath.addDays(1, to: calendar.startOfDay(for: Date()), calendar: calendar)
        let due: Date
        if task.dueHasTime, let current = task.dueDate {
            due = DayMath.date(on: tomorrow, minutesSinceMidnight: DayMath.minutesSinceMidnight(current, calendar: calendar), calendar: calendar)
        } else {
            due = tomorrow
        }
        perform($error) { try app.store.tasks.apply(TaskPatch(id: task.id.uuidString, dueDate: .some(due)), to: task) }
    }
}

extension TaskView {
    var title: String {
        switch self {
        case .today: "Today"
        case .upcoming: "Upcoming"
        case .scheduled: "Scheduled"
        case .overdue: "Overdue"
        case .completed: "Completed"
        case .all: "All"
        }
    }

    var emptyTitle: String {
        switch self {
        case .today: "Nothing due today"
        case .overdue: "Nothing overdue"
        case .completed: "No completed tasks"
        default: "No tasks"
        }
    }

    var emptyMessage: String {
        switch self {
        case .today: "Add a task or plan your day in the Planner."
        case .overdue: "You are on top of things."
        default: "Tasks you add appear here."
        }
    }
}

extension TaskSort {
    var title: String {
        switch self {
        case .smart: "Smart"
        case .dueDate: "Due date"
        case .priority: "Priority"
        case .title: "Title"
        case .created: "Recently added"
        }
    }
}

/// A task with its completion check, due date, priority and subtask count.
struct TaskRow: View {
    @Environment(AppModel.self) private var app
    let task: TaskItem
    @Binding var error: String?

    var body: some View {
        let calendar = app.store.tasks.calendar
        let snapshot = app.store.tasks.snapshot(of: task)
        HStack(alignment: .firstTextBaseline, spacing: StandardSpacing.xs) {
            CompletionCheck(isOn: task.isCompleted) {
                perform($error) { _ = try app.store.tasks.setCompleted(task, !task.isCompleted) }
            }
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title)
                    .font(StandardFont.body)
                    .strikethrough(task.isCompleted, color: StandardColor.textTertiary)
                    .foregroundStyle(task.isCompleted ? StandardColor.textSecondary : StandardColor.textPrimary)
                HStack(spacing: StandardSpacing.xs) {
                    if let start = snapshot.notBefore, !task.isCompleted {
                        Label(Self.frameText(start: start, due: task.dueDate, calendar: calendar),
                              systemImage: snapshot.hasStarted(on: Date(), calendar: calendar) ? "clock.badge.checkmark" : "clock")
                    }
                    if let due = task.dueDate, snapshot.notBefore == nil || task.isCompleted {
                        Label(DayText.due(due, hasTime: task.dueHasTime, calendar: calendar), systemImage: "calendar")
                            .foregroundStyle(snapshot.isOverdue(now: Date(), calendar: calendar) ? StandardColor.destructive : StandardColor.textSecondary)
                    }
                    if task.recurrence != nil {
                        Image(systemName: "repeat").accessibilityLabel("Repeats")
                    }
                    if snapshot.subtaskCount > 0 {
                        Label("\(snapshot.completedSubtaskCount)/\(snapshot.subtaskCount)", systemImage: "checklist")
                    }
                    if let list = task.list?.name { Text(list) }
                }
                .font(StandardFont.caption)
                .foregroundStyle(StandardColor.textSecondary)
                .labelStyle(.titleAndIcon)
            }
            Spacer(minLength: 0)
            PriorityMark(task.priority)
        }
        .padding(.vertical, 2)
    }

    /// "From Mon 14" or "Mon 14 – Fri 18" for a task with a time frame.
    static func frameText(start: Date, due: Date?, calendar: Calendar) -> String {
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).day()
        guard let due else { return "From \(start.formatted(style))" }
        return "\(start.formatted(style)) – \(due.formatted(style))"
    }
}

/// Create, rename and delete task lists.
struct TaskListsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        NavigationStack {
            List {
                Section {
                    ForEach(app.store.tasks.lists()) { list in
                        HStack {
                            CategoryDot(list.colorHex)
                            Text(list.name)
                            Spacer()
                            Text("\((list.tasks ?? []).filter { !$0.isCompleted }.count)").foregroundStyle(StandardColor.textSecondary)
                        }
                    }
                    .onDelete { offsets in
                        let lists = app.store.tasks.lists()
                        perform($error) { for index in offsets { try app.store.tasks.deleteList(lists[index]) } }
                    }
                } footer: {
                    Text("Deleting a list keeps its tasks; they move to the Inbox.")
                        .sectionText()
                }
                Section {
                    HStack {
                        TextField("Name", text: $newName)
                        Button("Add") {
                            let name = newName.trimmingCharacters(in: .whitespaces)
                            guard !name.isEmpty else { return }
                            let color = StandardColor.categoryPalette[app.store.tasks.lists().count % StandardColor.categoryPalette.count]
                            perform($error) { _ = try app.store.tasks.createList(name: name, colorHex: color) }
                            newName = ""
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } header: { Text("New list").sectionText() }
            }
            .navigationTitle("Lists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .errorAlert($error)
        }
    }
}
