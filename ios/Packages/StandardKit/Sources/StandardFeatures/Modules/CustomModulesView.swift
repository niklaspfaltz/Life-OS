import Charts
import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

// MARK: List

/// The user's own modules (More → My modules): trackers they or their Claude defined.
struct CustomModulesView: View {
    @Environment(AppModel.self) private var app
    @State private var creating = false
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        let modules = app.store.custom.modules()
        let now = Date()
        List {
            if modules.isEmpty {
                EmptyStateView(symbol: "square.stack", title: "No modules yet",
                               message: "Track anything you like, such as water, mood or reading. Create a module here or ask your Claude to propose one.",
                               actionTitle: "New module") { creating = true }
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(modules) { module in
                        NavigationLink { CustomModuleDetail(module: module) } label: { CustomModuleRow(module: module, now: now) }
                            .contextMenu {
                                if let index = modules.firstIndex(where: { $0.id == module.id }) {
                                    Button("Move up", systemImage: "arrow.up") { move(modules, from: index, by: -1) }
                                        .disabled(index == 0)
                                    Button("Move down", systemImage: "arrow.down") { move(modules, from: index, by: 1) }
                                        .disabled(index == modules.count - 1)
                                }
                            }
                    }
                } footer: {
                    Text("Your connected Claude can propose new modules and changes. Nothing changes until you approve it.")
                        .sectionText()
                }
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .navigationTitle("My modules")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { AddButton(label: "New module") { creating = true } } }
        .sheet(isPresented: $creating) { CustomModuleEditor(module: nil) }
        .errorAlert($error)
    }

    private func move(_ modules: [CustomModule], from index: Int, by offset: Int) {
        var ordered = modules
        let target = index + offset
        guard ordered.indices.contains(target) else { return }
        ordered.swapAt(index, target)
        perform($error) { try app.store.custom.reorder(ordered) }
    }
}

struct CustomModuleIcon: View {
    let symbol: String
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .medium))
            .foregroundStyle(StandardColor.accent)
            .frame(width: size, height: size)
            .background(StandardColor.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: StandardRadius.small, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct CustomModuleRow: View {
    @Environment(AppModel.self) private var app
    let module: CustomModule
    let now: Date

    var body: some View {
        let definition = module.definition
        let entries = module.entrySnapshots
        let calendar = app.store.custom.calendar
        let today = CustomModuleStats.today(entries, definition: definition, now: now, calendar: calendar)
        HStack(spacing: StandardSpacing.s) {
            CustomModuleIcon(symbol: definition.symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(definition.name).font(StandardFont.body).foregroundStyle(StandardColor.textPrimary)
                Text(CustomModuleStats.todaySummary(entries, definition: definition, now: now, calendar: calendar))
                    .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
            }
            Spacer(minLength: StandardSpacing.xs)
            if let progress = CustomModuleStats.goalProgress(today: today, definition: definition) {
                ProgressRing(progress: progress).frame(width: 28, height: 28).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// A module on Home: today's value, a link to the module and a quick "add entry".
struct CustomModuleHomeRow: View {
    @Environment(AppModel.self) private var app
    let module: CustomModule
    let now: Date
    let add: () -> Void

    var body: some View {
        let definition = module.definition
        HStack(spacing: StandardSpacing.xs) {
            NavigationLink { CustomModuleDetail(module: module) } label: {
                CustomModuleRow(module: module, now: now).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: add) {
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(StandardColor.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add entry to \(definition.name)")
        }
        .padding(.leading, StandardSpacing.xs)
    }
}

// MARK: Detail

struct CustomModuleDetail: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let module: CustomModule
    @State private var editing = false
    @State private var addingEntry = false
    @State private var editingEntry: CustomEntry?
    @State private var deletingEntry: CustomEntry?
    @State private var confirmDelete = false
    @State private var confirmUndo = false
    @State private var showAllEntries = false
    @State private var error: String?

    private static let chartDays = 14
    private static let entryPreviewCount = 50

    var body: some View {
        let _ = app.store.changes.revision
        // After deletion the view is on its way out; a deleted model must not be read.
        if module.isDeleted || module.modelContext == nil {
            Color.clear
        } else {
            detail
        }
    }

    @ViewBuilder
    private var detail: some View {
        let definition = module.definition
        let calendar = app.store.custom.calendar
        let now = Date()
        let entries = app.store.custom.entries(of: module)
        let snapshots = entries.map { $0.snapshot(moduleID: module.id) }
        let today = CustomModuleStats.today(snapshots, definition: definition, now: now, calendar: calendar)
        let shown = showAllEntries ? entries : Array(entries.prefix(Self.entryPreviewCount))
        let deleteTitle = entries.isEmpty ? "Delete module" : "Delete module and \(entries.count) entries"
        List {
            Section {
                HStack(spacing: StandardSpacing.m) {
                    CustomModuleIcon(symbol: definition.symbol, size: 48)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(definition.name).font(StandardFont.title)
                        Text(CustomModuleStats.todaySummary(snapshots, definition: definition, now: now, calendar: calendar))
                            .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                    }
                    Spacer(minLength: 0)
                    if let progress = CustomModuleStats.goalProgress(today: today, definition: definition) {
                        ZStack {
                            ProgressRing(progress: progress, lineWidth: 5)
                            Text("\(Int((progress * 100).rounded()))%").font(StandardFont.caption.monospacedDigit())
                        }
                        .frame(width: 56, height: 56)
                    }
                }
                .padding(.vertical, StandardSpacing.xs)
                .accessibilityElement(children: .combine)
                Button("Add entry", systemImage: "plus") { addingEntry = true }
            }
            if definition.chart != .none {
                Section {
                    chart(definition, snapshots: snapshots, now: now, calendar: calendar)
                } header: { Text("Last \(Self.chartDays) days").sectionText() }
            }
            Section {
                if entries.isEmpty {
                    Text("No entries yet.").foregroundStyle(StandardColor.textSecondary)
                }
                ForEach(shown) { entry in
                    Button { editingEntry = entry } label: { CustomEntryRow(entry: entry, definition: definition) }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("Delete", systemImage: "trash") { deletingEntry = entry }.tint(StandardColor.destructive)
                        }
                }
                if entries.count > shown.count {
                    Button("Show all \(entries.count) entries") { showAllEntries = true }
                }
            } header: { Text("Entries").sectionText() }
            Section {
                ForEach(Array(module.history.reversed())) { revision in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(revision.summary).font(StandardFont.callout)
                        Text("\(revision.date.formatted(date: .abbreviated, time: .shortened)) · \(revision.source == .claude ? "by Claude" : "by you")")
                            .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                if app.store.custom.canUndo(module) {
                    Button("Undo last change", systemImage: "arrow.uturn.backward") { confirmUndo = true }
                }
            } header: { Text("Changes").sectionText() }
            Section {
                Button("Delete module", role: .destructive) { confirmDelete = true }
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .navigationTitle(definition.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Edit") { editing = true } } }
        .sheet(isPresented: $editing) { CustomModuleEditor(module: module) }
        .sheet(isPresented: $addingEntry) { CustomEntryEditor(module: module, entry: nil) }
        .sheet(item: $editingEntry) { entry in CustomEntryEditor(module: module, entry: entry) }
        .confirmationDialog("Delete this entry?", isPresented: Binding(get: { deletingEntry != nil }, set: { if !$0 { deletingEntry = nil } }),
                            titleVisibility: .visible, presenting: deletingEntry) { entry in
            Button("Delete entry", role: .destructive) { perform($error) { try app.store.custom.deleteEntry(entry) } }
        }
        .confirmationDialog("Undo the last change?", isPresented: $confirmUndo, titleVisibility: .visible) {
            Button("Undo") { perform($error) { try app.store.custom.undoLastChange(of: module) } }
        } message: {
            Text(module.history.last?.summary ?? "")
        }
        .confirmationDialog("Delete “\(definition.name)”?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(deleteTitle, role: .destructive) { deleteModule() }
        } message: {
            Text("This cannot be undone.")
        }
        .errorAlert($error)
    }

    private func chart(_ definition: CustomModuleDefinition, snapshots: [CustomEntrySnapshot], now: Date, calendar: Calendar) -> some View {
        let series = CustomModuleStats.series(snapshots, definition: definition, days: Self.chartDays, now: now, calendar: calendar)
        let points = series.compactMap { point in point.value.map { CustomChartPoint(day: point.day, value: $0) } }
        let start = series.first?.day ?? now
        let end = DayMath.addDays(1, to: series.last?.day ?? now, calendar: calendar)
        let label = definition.primaryField?.name ?? "Entries"
        return Chart {
            ForEach(points) { point in
                if definition.chart == .line {
                    LineMark(x: .value("Day", point.day, unit: .day), y: .value(label, point.value))
                        .foregroundStyle(StandardColor.accent)
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Day", point.day, unit: .day), y: .value(label, point.value))
                        .foregroundStyle(StandardColor.accent)
                } else {
                    BarMark(x: .value("Day", point.day, unit: .day), y: .value(label, point.value))
                        .foregroundStyle(StandardColor.accent.opacity(0.85))
                        .cornerRadius(3)
                }
            }
            if let goal = definition.dailyGoal {
                RuleMark(y: .value("Goal", goal))
                    .foregroundStyle(StandardColor.textTertiary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
        .chartXScale(domain: start...end)
        .frame(height: 160)
        .overlay {
            if points.isEmpty {
                Text("No values in the last \(Self.chartDays) days.").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            }
        }
        .padding(.vertical, StandardSpacing.xs)
        .accessibilityLabel("\(definition.name), last \(Self.chartDays) days")
    }

    private func deleteModule() {
        do {
            try app.store.custom.delete(module)
            dismiss()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
    }
}

private struct CustomChartPoint: Identifiable {
    let day: Date
    let value: Double
    var id: Date { day }
}

struct CustomEntryRow: View {
    let entry: CustomEntry
    let definition: CustomModuleDefinition

    var body: some View {
        let values = entry.values
        let shown = definition.fields.compactMap { field in values[field.id].map { (field, $0) } }
        VStack(alignment: .leading, spacing: 2) {
            Text("\(DayText.relative(entry.date)), \(entry.date.formatted(date: .omitted, time: .shortened))")
                .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
            if !shown.isEmpty {
                Text(shown.map { "\($0.0.name): \(CustomFormat.value($0.1, field: $0.0))" }.joined(separator: " · "))
                    .font(StandardFont.callout).foregroundStyle(StandardColor.textPrimary)
                    .accessibilityLabel(shown.map { "\($0.0.name): \(Self.spoken($0.1, field: $0.0))" }.joined(separator: ", "))
            }
            if !entry.note.isEmpty {
                Text(entry.note).font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Ratings are read as "4 of 5" rather than as star characters.
    static func spoken(_ value: JSONValue, field: CustomField) -> String {
        if field.type == .rating, let rating = value.intValue { return "\(rating) of 5" }
        return CustomFormat.value(value, field: field)
    }
}

// MARK: Entry editor

struct CustomEntryEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let module: CustomModule
    let entry: CustomEntry?

    @State private var date = Date()
    @State private var numbers: [String: String] = [:]
    @State private var texts: [String: String] = [:]
    @State private var flags: [String: Bool] = [:]
    @State private var ratings: [String: Int] = [:]
    @State private var days: [String: Date] = [:]
    @State private var choices: [String: String] = [:]
    @State private var note = ""
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        let definition = module.definition
        NavigationStack {
            Form {
                Section {
                    ForEach(definition.fields) { field in fieldRow(field) }
                } footer: {
                    if definition.fields.contains(where: \.isRequired) {
                        Text("Required: " + definition.fields.filter(\.isRequired).map(\.name).joined(separator: ", ")).sectionText()
                    }
                }
                Section {
                    DatePicker("When", selection: $date, displayedComponents: [.date, .hourAndMinute])
                    TextField("Note (optional)", text: $note, axis: .vertical).lineLimit(1...4)
                }
            }
            .navigationTitle(entry == nil ? definition.name : "Edit entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(definition) } }
            }
            .errorAlert($error)
            .onAppear { load(definition) }
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: CustomField) -> some View {
        switch field.type {
        case .number:
            HStack {
                Text(field.name)
                Spacer(minLength: StandardSpacing.s)
                TextField("Value", text: Binding(get: { numbers[field.id] ?? "" }, set: { numbers[field.id] = $0 }))
                    .keyboardType((field.minimum ?? -1) >= 0 ? .decimalPad : .numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 160)
                    .accessibilityLabel(field.name)
                    .accessibilityIdentifier("entry.\(field.id)")
                if let unit = field.unit { Text(unit).foregroundStyle(StandardColor.textSecondary) }
            }
        case .text:
            TextField(field.name, text: Binding(get: { texts[field.id] ?? "" }, set: { texts[field.id] = $0 }), axis: .vertical)
                .lineLimit(1...4)
                .accessibilityIdentifier("entry.\(field.id)")
        case .toggle:
            Picker(field.name, selection: Binding<Bool?>(get: { flags[field.id] }, set: { flags[field.id] = $0 })) {
                Text("Not set").tag(Bool?.none)
                Text("Yes").tag(Bool?.some(true))
                Text("No").tag(Bool?.some(false))
            }
        case .rating:
            RatingPicker(title: field.name, value: Binding<Int?>(get: { ratings[field.id] }, set: { ratings[field.id] = $0 }))
        case .date:
            OptionalDateRow(title: field.name, date: Binding<Date?>(get: { days[field.id] }, set: { days[field.id] = $0 }),
                            defaultDate: Calendar.current.startOfDay(for: date))
        case .choice:
            Picker(field.name, selection: Binding<String?>(get: { choices[field.id] }, set: { choices[field.id] = $0 })) {
                Text("Not set").tag(String?.none)
                ForEach(field.choices, id: \.self) { Text($0).tag(String?.some($0)) }
            }
        }
    }

    private func load(_ definition: CustomModuleDefinition) {
        guard !loaded else { return }
        loaded = true
        guard let entry else { return }
        date = entry.date
        note = entry.note
        let calendar = app.store.custom.calendar
        for field in definition.fields {
            guard let value = entry.values[field.id] else { continue }
            switch field.type {
            case .number: numbers[field.id] = value.doubleValue.map { CustomFormat.editingText($0) }
            case .text: texts[field.id] = value.stringValue
            case .toggle: flags[field.id] = value.boolValue
            case .rating: ratings[field.id] = value.intValue
            case .date: days[field.id] = value.stringValue.flatMap { DayMath.parseDayKey($0, calendar: calendar) }
            case .choice: choices[field.id] = value.stringValue
            }
        }
    }

    private func save(_ definition: CustomModuleDefinition) {
        let calendar = app.store.custom.calendar
        var values: [String: JSONValue] = [:]
        for field in definition.fields {
            switch field.type {
            case .number:
                let text = (numbers[field.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { break }
                guard let number = CustomFormat.parseNumber(text) else {
                    error = "\(field.name) is not a number."
                    return
                }
                if let minimum = field.minimum, number < minimum {
                    error = "\(field.name) must be at least \(CustomFormat.number(minimum))."
                    return
                }
                if let maximum = field.maximum, number > maximum {
                    error = "\(field.name) must be at most \(CustomFormat.number(maximum))."
                    return
                }
                values[field.id] = .number(number)
            case .text:
                let text = (texts[field.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { values[field.id] = .string(text) }
            case .toggle:
                if let flag = flags[field.id] { values[field.id] = .bool(flag) }
            case .rating:
                if let rating = ratings[field.id] { values[field.id] = .number(Double(rating)) }
            case .date:
                if let day = days[field.id] { values[field.id] = .string(DayMath.dayKey(day, calendar: calendar)) }
            case .choice:
                if let choice = choices[field.id] { values[field.id] = .string(choice) }
            }
            if field.isRequired, values[field.id] == nil {
                error = "\(field.name) is required."
                return
            }
        }
        do {
            if let entry {
                try app.store.custom.replaceEntry(entry, date: date, values: values, note: note)
            } else {
                try app.store.custom.addEntry(to: module, date: date, values: values, note: note)
            }
            Haptics.success()
            dismiss()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
    }
}

/// One to five stars; tapping the current rating clears it.
struct RatingPicker: View {
    let title: String
    @Binding var value: Int?

    var body: some View {
        HStack {
            Text(title)
            Spacer(minLength: StandardSpacing.s)
            HStack(spacing: 0) {
                ForEach(1...5, id: \.self) { star in
                    let filled = (value ?? 0) >= star
                    Image(systemName: filled ? "star.fill" : "star")
                        .foregroundStyle(filled ? StandardColor.accent : StandardColor.textTertiary)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            value = value == star ? nil : star
                            Haptics.selection()
                        }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value.map { "\($0) of 5" } ?? "Not set")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(5, (value ?? 0) + 1)
            case .decrement: if let current = value { value = current > 1 ? current - 1 : nil }
            @unknown default: break
            }
        }
    }
}

// MARK: Module editor

/// A field being edited in `CustomModuleEditor` (a new one has no id yet).
struct CustomFieldEditing: Identifiable, Hashable {
    var field: CustomField
    var isNew: Bool
    var id: String { isNew ? "new" : field.id }
}

struct CustomModuleEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let module: CustomModule?

    @State private var draft = CustomModuleDefinition(name: "", fields: [])
    @State private var goalText = ""
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. Water", text: $draft.name)
                        .font(StandardFont.headline)
                        .accessibilityIdentifier("module.name")
                }
                Section {
                    CustomSymbolGrid(selection: $draft.symbol)
                } header: { Text("Symbol").sectionText() }
                Section {
                    ForEach(Array(draft.fields.enumerated()), id: \.element.id) { index, field in
                        NavigationLink(value: CustomFieldEditing(field: field, isNew: false)) { CustomFieldRow(field: field) }
                            .contextMenu {
                                Button("Move up", systemImage: "arrow.up") { draft.fields.swapAt(index, index - 1) }.disabled(index == 0)
                                Button("Move down", systemImage: "arrow.down") { draft.fields.swapAt(index, index + 1) }
                                    .disabled(index == draft.fields.count - 1)
                            }
                    }
                    .onDelete(perform: removeFields)
                    if draft.fields.count < CustomModuleLimits.fieldCount {
                        NavigationLink(value: CustomFieldEditing(field: CustomField(id: "", name: "", type: .number), isNew: true)) {
                            Label("Add field", systemImage: "plus")
                        }
                    }
                } header: {
                    Text("Fields").sectionText()
                } footer: {
                    Text(module == nil ? "What you record each time, such as an amount in ml or a rating."
                                       : "Removed fields keep their values. A field's type cannot change.")
                        .sectionText()
                }
                if !draft.removedFields.isEmpty {
                    Section {
                        ForEach(draft.removedFields) { field in
                            HStack {
                                CustomFieldRow(field: field)
                                Spacer(minLength: StandardSpacing.s)
                                Button("Restore") { restore(field) }.buttonStyle(.borderless)
                            }
                        }
                    } header: { Text("Removed fields").sectionText() }
                }
                Section {
                    Picker("Summarise by", selection: primaryField) {
                        Text("Number of entries").tag(String?.none)
                        ForEach(draft.fields.filter { $0.type.isMeasurable }) { Text($0.name).tag(String?.some($0.id)) }
                    }
                    if draft.primaryFieldID != nil {
                        Picker("Per day", selection: $draft.aggregation) {
                            ForEach(CustomAggregation.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    Picker("Chart", selection: $draft.chart) {
                        ForEach(CustomChartStyle.allCases) { Text($0.title).tag($0) }
                    }
                    HStack {
                        Text("Daily goal")
                        Spacer(minLength: StandardSpacing.s)
                        TextField("None", text: $goalText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 160)
                            .accessibilityLabel("Daily goal")
                    }
                    Toggle("Show on Home", isOn: $draft.showOnHome)
                } header: { Text("Summary").sectionText() }
            }
            .navigationTitle(module == nil ? "New module" : "Edit module")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: CustomFieldEditing.self) { editing in
                CustomFieldEditor(editing: editing, takenIDs: Set(draft.fields.map(\.id) + draft.removedFields.map(\.id))) { field in
                    apply(field)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.fields.isEmpty)
                }
            }
            .errorAlert($error)
            .onAppear(perform: load)
        }
    }

    private var primaryField: Binding<String?> {
        Binding(get: { draft.primaryFieldID }, set: { id in
            draft.primaryFieldID = id
            draft.aggregation = id.flatMap { draft.field($0) }?.type.defaultAggregation ?? .count
        })
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let module else { return }
        draft = module.definition
        goalText = draft.dailyGoal.map { CustomFormat.editingText($0) } ?? ""
    }

    private func apply(_ field: CustomField) {
        if let index = draft.fields.firstIndex(where: { $0.id == field.id }) {
            draft.fields[index] = field
        } else {
            draft.fields.append(field)
            // Like a module Claude creates: the first number, rating or yes/no field is charted.
            if draft.primaryFieldID == nil, field.type.isMeasurable, draft.fields.filter({ $0.type.isMeasurable }).count == 1, module == nil {
                draft.primaryFieldID = field.id
                draft.aggregation = field.type.defaultAggregation
            }
        }
    }

    private func removeFields(at offsets: IndexSet) {
        let removed = offsets.map { draft.fields[$0] }
        draft.fields.remove(atOffsets: offsets)
        for field in removed {
            if draft.primaryFieldID == field.id {
                draft.primaryFieldID = nil
                draft.aggregation = .count
            }
            // Fields that were saved before keep their values and can be restored.
            if module?.definition.field(field.id) != nil { draft.removedFields.append(field) }
        }
    }

    private func restore(_ field: CustomField) {
        draft.removedFields.removeAll { $0.id == field.id }
        draft.fields.append(field)
    }

    private func save() {
        var definition = draft
        let goal = goalText.trimmingCharacters(in: .whitespacesAndNewlines)
        if goal.isEmpty {
            definition.dailyGoal = nil
        } else if let value = CustomFormat.parseNumber(goal), value > 0 {
            definition.dailyGoal = value
        } else {
            error = "The daily goal must be a number above 0."
            return
        }
        do {
            if let module {
                try app.store.custom.update(module, to: definition, source: .user)
            } else {
                try app.store.custom.create(definition, source: .user)
            }
            Haptics.success()
            dismiss()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
    }
}

struct CustomFieldRow: View {
    let field: CustomField

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(field.name).foregroundStyle(StandardColor.textPrimary)
            Text(detail).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts = [field.type.title]
        if let unit = field.unit { parts.append(unit) }
        if field.type == .choice { parts.append(field.choices.joined(separator: ", ")) }
        if field.isRequired { parts.append("required") }
        return parts.joined(separator: " · ")
    }
}

struct CustomSymbolGrid: View {
    @Binding var selection: String

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44, maximum: 56), spacing: StandardSpacing.xs)], spacing: StandardSpacing.xs) {
            ForEach(CustomModuleSymbols.all, id: \.self) { symbol in
                let selected = symbol == selection
                Button { selection = symbol } label: {
                    Image(systemName: symbol)
                        .font(.body)
                        .foregroundStyle(selected ? StandardColor.background : StandardColor.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(selected ? StandardColor.accent : StandardColor.background,
                                    in: RoundedRectangle(cornerRadius: StandardRadius.small, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.spokenName(symbol))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, StandardSpacing.xxs)
    }

    static func spokenName(_ symbol: String) -> String {
        symbol.replacingOccurrences(of: ".fill", with: "").replacingOccurrences(of: ".", with: " ")
    }
}

// MARK: Field editor

struct CustomFieldEditor: View {
    @Environment(\.dismiss) private var dismiss
    let editing: CustomFieldEditing
    let takenIDs: Set<String>
    let onSave: (CustomField) -> Void

    @State private var name = ""
    @State private var type: CustomFieldType = .number
    @State private var unit = ""
    @State private var minimumText = ""
    @State private var maximumText = ""
    @State private var choices: [String] = []
    @State private var choiceText = ""
    @State private var isRequired = false
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Name, e.g. Amount", text: $name)
                    .accessibilityIdentifier("field.name")
                if editing.isNew {
                    Picker("Type", selection: $type) {
                        ForEach(CustomFieldType.allCases) { Text($0.title).tag($0) }
                    }
                } else {
                    LabeledContent("Type", value: type.title)
                }
                Toggle("Required", isOn: $isRequired)
            } footer: {
                Text(type.hint).sectionText()
            }
            if type == .number {
                Section {
                    TextField("Unit, e.g. ml", text: $unit)
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("field.unit")
                    limitRow("Minimum", text: $minimumText)
                    limitRow("Maximum", text: $maximumText)
                }
            }
            if type == .choice {
                Section {
                    ForEach(choices, id: \.self) { Text($0) }
                        .onDelete { choices.remove(atOffsets: $0) }
                    HStack {
                        TextField("Add option", text: $choiceText)
                            .onSubmit(addChoice)
                        Button("Add", action: addChoice)
                            .disabled(choiceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } header: {
                    Text("Options").sectionText()
                } footer: {
                    Text("\(CustomModuleLimits.choiceCount.lowerBound) to \(CustomModuleLimits.choiceCount.upperBound) options.").sectionText()
                }
            }
        }
        .navigationTitle(editing.isNew ? "New field" : "Edit field")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", action: save).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .errorAlert($error)
        .onAppear(perform: load)
    }

    private func limitRow(_ title: String, text: Binding<String>) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: StandardSpacing.s)
            TextField("None", text: text)
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 160)
                .accessibilityLabel(title)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let field = editing.field
        name = field.name
        type = field.type
        unit = field.unit ?? ""
        minimumText = field.minimum.map { CustomFormat.editingText($0) } ?? ""
        maximumText = field.maximum.map { CustomFormat.editingText($0) } ?? ""
        choices = field.choices
        isRequired = field.isRequired
    }

    private func addChoice() {
        let text = choiceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if !choices.contains(where: { $0.lowercased() == text.lowercased() }) { choices.append(text) }
        choiceText = ""
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var field = editing.field
        if editing.isNew {
            field = CustomField(id: CustomModuleLimits.fieldID(for: trimmed, taken: takenIDs), name: trimmed, type: type)
        }
        field.name = trimmed
        field.isRequired = isRequired
        let unitText = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        field.unit = type == .number && !unitText.isEmpty ? unitText : nil
        field.choices = type == .choice ? choices : []
        do {
            if type == .number {
                field.minimum = try limit(minimumText, "minimum")
                field.maximum = try limit(maximumText, "maximum")
            } else {
                field.minimum = nil
                field.maximum = nil
            }
            try CustomModuleLimits.validate(field)
        } catch {
            self.error = String(describing: error)
            return
        }
        onSave(field)
        dismiss()
    }

    /// nil: no limit.
    private func limit(_ text: String, _ name: String) throws -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        guard let value = CustomFormat.parseNumber(trimmed) else { throw ToolWriteError("The \(name) is not a number.") }
        return value
    }
}

extension CustomFieldType {
    var hint: String {
        switch self {
        case .number: "A number, such as 250 ml or 7.5 hours."
        case .text: "A few words or a sentence."
        case .toggle: "Yes or no."
        case .rating: "One to five stars."
        case .date: "A calendar day."
        case .choice: "One of a few options you define."
        }
    }
}
