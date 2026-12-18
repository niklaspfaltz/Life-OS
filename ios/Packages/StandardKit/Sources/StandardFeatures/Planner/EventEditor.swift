import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

enum EventEditorTarget: Identifiable {
    case new(Date)
    case existing(AgendaEvent)
    /// A new event with its title and time filled in: a suggestion or a time block that goes
    /// into the calendar. Nothing is saved until the user taps Save.
    case prefilled(title: String, start: Date, end: Date)

    var id: String {
        switch self {
        case .new(let day): "new-\(day.timeIntervalSince1970)"
        case .existing(let event): event.id
        case .prefilled(let title, let start, _): "prefilled-\(title)-\(start.timeIntervalSince1970)"
        }
    }
}

/// Creates or edits an event. STANDARD events are edited in place; Apple Calendar events are
/// changed only when the user saves here (one occurrence, never the whole series).
struct EventEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let target: EventEditorTarget
    /// Called after a new event was saved (the day planner notes the suggestion as planned).
    var onCreated: (() -> Void)?

    /// Where the last new event went, so the next one goes there too (this device only).
    @AppStorage("eventEditor.destination") private var lastDestination = EventDraft.Destination.standard.rawValue
    @State private var title = ""
    @State private var start = Date()
    @State private var end = Date().addingTimeInterval(3600)
    @State private var isAllDay = false
    @State private var location = ""
    @State private var notes = ""
    @State private var recurrence: RecurrenceRule?
    @State private var colorHex: String?
    @State private var destination: EventDraft.Destination = .standard
    @State private var reminder: Int?
    @State private var loaded = false
    @State private var confirmDelete = false
    @State private var error: String?

    private var existing: AgendaEvent? {
        if case .existing(let event) = target { return event }
        return nil
    }

    /// The STANDARD event being edited (recurring occurrences carry "UUID@epoch" ids).
    private var standardEvent: StandardEvent? {
        guard let event = existing, event.source == .standard else { return nil }
        let base = event.id.split(separator: "@").first.map(String.init) ?? event.id
        return UUID(uuidString: base).flatMap { app.store.planner.event(id: $0) }
    }

    private var isApple: Bool { existing?.source == .apple || (existing == nil && destination == .apple) }

    private var canWriteApple: Bool { app.calendarProvider.access.canRead || app.calendarProvider.access == .writeOnly }

    /// An entry of the day with the same title at about the same time: saving would copy it.
    private var duplicate: AgendaEvent? {
        guard existing == nil, !title.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let calendar = app.store.planner.calendar
        let day = DayMath.dayInterval(containing: start, calendar: calendar)
        var events = app.store.planner.occurrences(in: day)
        if app.calendarProvider.providesEvents { events += app.calendarProvider.events(in: day) }
        return CalendarDuplicates.match(title: title, start: start, isAllDay: isAllDay, in: events, calendar: calendar)
    }
    private var isReadOnly: Bool { existing.map { !$0.isEditable } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title).font(StandardFont.headline)
                    TextField("Location", text: $location)
                }
                .disabled(isReadOnly)
                Section {
                    Toggle("All day", isOn: $isAllDay).disabled(existing?.isRecurring == true && isApple)
                    DatePicker("Starts", selection: $start, displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute])
                        .onChange(of: start) { old, new in
                            if end <= new { end = new.addingTimeInterval(max(end.timeIntervalSince(old), 1800)) }
                        }
                    DatePicker("Ends", selection: $end, in: start..., displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute])
                    if !isApple {
                        RecurrencePicker(rule: $recurrence)
                        Picker("Alert", selection: $reminder) {
                            Text("None").tag(Int?.none)
                            Text("At start").tag(Int?.some(0))
                            Text("10 minutes before").tag(Int?.some(10))
                            Text("30 minutes before").tag(Int?.some(30))
                            Text("1 hour before").tag(Int?.some(60))
                        }
                    }
                }
                .disabled(isReadOnly || (isApple && existing?.isRecurring == true))
                if existing == nil {
                    Section {
                        Picker("Calendar", selection: $destination) {
                            Text("Life OS").tag(EventDraft.Destination.standard)
                            Text("Apple Calendar").tag(EventDraft.Destination.apple)
                        }
                        .disabled(!canWriteApple)
                    } footer: {
                        Text(destination == .apple ? "Saved to your default Apple calendar (Settings → Calendar)." : "Kept in Life OS and synced with iCloud.")
                            .sectionText()
                    }
                    if let duplicate {
                        Section {
                            let place = duplicate.calendarName ?? "your calendar"
                            let when = duplicate.isAllDay ? "that day" : "at " + duplicate.start.formatted(date: .omitted, time: .shortened)
                            Label("“\(duplicate.title)” is already in \(place) \(when).", systemImage: "exclamationmark.circle")
                                .font(StandardFont.callout)
                                .foregroundStyle(StandardColor.textSecondary)
                        }
                    }
                }
                if !isApple {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(StandardColor.categoryPalette, id: \.self) { hex in
                                    Button { colorHex = hex } label: {
                                        Circle().fill(StandardColor.category(hex)).frame(width: 28, height: 28)
                                            .overlay(Circle().strokeBorder(StandardColor.textPrimary, lineWidth: colorHex == hex ? 2 : 0))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Colour \(hex)")
                                }
                            }
                        }
                    } header: { Text("Colour").sectionText() }
                }
                Section {
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(3...10)
                } header: { Text("Notes").sectionText() }
                .disabled(isReadOnly)
                if let existing {
                    Section {
                        if existing.source == .apple {
                            Label(existing.calendarName ?? "Apple Calendar", systemImage: "calendar")
                            if isReadOnly { Text("This calendar is read-only.").foregroundStyle(StandardColor.textSecondary) }
                            if existing.isRecurring { Text("Repeating Apple events can be renamed here; change their time in the Calendar app.").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary) }
                        } else if standardEvent != nil {
                            Button("Delete event", role: .destructive) { confirmDelete = true }
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "New event" : "Event")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if !isReadOnly {
                    ToolbarItem(placement: .confirmationAction) {
                        // A copy of what is already there is only saved on purpose.
                        Button(duplicate == nil ? "Save" : "Add anyway", action: save)
                            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .confirmationDialog(standardEvent?.recurrence != nil ? "Delete every occurrence of this event?" : "Delete this event?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let event = standardEvent { perform($error) { try app.store.planner.delete(event) } }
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
        switch target {
        case .new(let day):
            let calendar = app.store.planner.calendar
            let now = Date()
            let base = calendar.isDateInToday(day)
                ? calendar.nextDate(after: now, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? now
                : DayMath.date(on: day, minutesSinceMidnight: 9 * 60, calendar: calendar)
            start = base
            end = base.addingTimeInterval(3600)
            restoreDestination()
        case .prefilled(let name, let from, let to):
            title = name
            start = from
            end = max(to, from.addingTimeInterval(300))
            restoreDestination()
        case .existing(let event):
            title = event.title
            start = event.start
            end = event.end
            isAllDay = event.isAllDay
            location = event.location ?? ""
            notes = event.notes ?? ""
            colorHex = event.colorHex
            if let model = standardEvent {
                // Edit the series from its first occurrence.
                start = model.start
                end = model.end
                recurrence = model.recurrence
                reminder = model.reminderMinutes
                colorHex = model.colorHex
            }
        }
    }

    private func restoreDestination() {
        if lastDestination == EventDraft.Destination.apple.rawValue, canWriteApple { destination = .apple }
    }

    private func save() {
        let calendar = app.store.planner.calendar
        var startDate = start, endDate = end
        if isAllDay {
            startDate = calendar.startOfDay(for: start)
            endDate = DayMath.addDays(1, to: calendar.startOfDay(for: end), calendar: calendar)
        }
        var ok = true
        perform($error) {
            do {
                if let existing, existing.source == .apple {
                    let timeChanged = startDate != existing.start || endDate != existing.end
                    let patch = EventPatch(id: existing.id, title: title, start: timeChanged && !existing.isRecurring ? startDate : nil,
                                           end: timeChanged && !existing.isRecurring ? endDate : nil, location: location, notes: notes)
                    try app.calendarProvider.updateEvent(externalID: existing.id, patch: patch)
                    app.refreshSnapshot()
                } else if let model = standardEvent {
                    model.title = title
                    model.start = startDate
                    model.end = endDate
                    model.isAllDay = isAllDay
                    model.location = location.isEmpty ? nil : location
                    model.notes = notes.isEmpty ? nil : notes
                    model.recurrence = recurrence
                    model.reminderMinutes = reminder
                    model.colorHex = colorHex
                    try app.store.planner.saveEdits(to: model)
                } else {
                    let draft = EventDraft(title: title, start: startDate, end: endDate, isAllDay: isAllDay,
                                           location: location.isEmpty ? nil : location, notes: notes.isEmpty ? nil : notes, destination: destination)
                    if destination == .apple {
                        _ = try app.calendarProvider.createEvent(draft, calendarID: app.preferences.planner.defaultAppleCalendarID)
                        app.refreshSnapshot()
                    } else {
                        _ = try app.store.planner.createEvent(draft, recurrence: recurrence, colorHex: colorHex, reminderMinutes: reminder)
                    }
                    lastDestination = destination.rawValue
                    onCreated?()
                }
            } catch {
                ok = false
                throw error
            }
        }
        if ok { dismiss() }
    }
}

/// Adds or edits a time block in the day plan.
struct TimeBlockEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let block: TimeBlock?
    let day: Date

    @State private var title = ""
    @State private var start = Date()
    @State private var end = Date()
    @State private var kind: TimeBlockKind = .task
    @State private var locked = false
    @State private var loaded = false
    @State private var movingToCalendar = false
    @State private var movedToCalendar = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title)
                    Picker("Kind", selection: $kind) {
                        ForEach(TimeBlockKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                Section {
                    DatePicker("Starts", selection: $start, displayedComponents: .hourAndMinute)
                    DatePicker("Ends", selection: $end, in: start..., displayedComponents: .hourAndMinute)
                    Toggle("Keep when re-planning", isOn: $locked)
                }
                if let block {
                    Section {
                        if let taskID = block.taskID, let task = app.store.tasks.task(id: taskID), !task.isCompleted {
                            Button("Mark task complete") {
                                perform($error) { _ = try app.store.tasks.setCompleted(task, true) }
                                dismiss()
                            }
                        }
                        // The block becomes a calendar entry (Life OS or Apple Calendar); it
                        // leaves the plan only once the entry is saved.
                        Button {
                            movingToCalendar = true
                        } label: {
                            Label("Move to calendar", systemImage: "calendar.badge.plus")
                        }
                        Button("Remove block", role: .destructive) {
                            perform($error) { try app.store.planner.deleteBlock(block) }
                            dismiss()
                        }
                    }
                }
            }
            .sheet(isPresented: $movingToCalendar, onDismiss: finishMove) {
                let times = plannedTimes()
                EventEditor(target: .prefilled(title: title, start: times.start, end: times.end)) { movedToCalendar = true }
            }
            .navigationTitle(block == nil ? "New time block" : "Time block")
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
                let calendar = app.store.planner.calendar
                if let block {
                    title = block.title
                    start = block.start
                    end = block.end
                    kind = block.kind
                    locked = block.isLocked
                } else {
                    start = DayMath.date(on: day, minutesSinceMidnight: app.preferences.planner.dayStartMinutes, calendar: calendar)
                    end = start.addingTimeInterval(3600)
                }
            }
        }
    }

    /// The times on the planned day.
    private func plannedTimes() -> (start: Date, end: Date) {
        let calendar = app.store.planner.calendar
        let s = DayMath.date(on: day, minutesSinceMidnight: DayMath.minutesSinceMidnight(start, calendar: calendar), calendar: calendar)
        let e = max(s.addingTimeInterval(300), DayMath.date(on: day, minutesSinceMidnight: DayMath.minutesSinceMidnight(end, calendar: calendar), calendar: calendar))
        return (s, e)
    }

    /// The entry was saved: the block leaves the plan, so the day does not show it twice.
    private func finishMove() {
        guard movedToCalendar, let block else { return }
        perform($error) { try app.store.planner.deleteBlock(block) }
        app.refreshDayOutlook()
        dismiss()
    }

    private func save() {
        let (s, e) = plannedTimes()
        perform($error) {
            if let block {
                block.kind = kind
                block.isLocked = locked
                try app.store.planner.updateBlock(block, start: s, end: e, title: title)
            } else {
                try app.store.planner.addBlock(PlannedBlock(title: title, interval: DateInterval(start: s, end: e), kind: kind), on: day)
                if locked, let created = app.store.planner.plan(for: day)?.sortedBlocks.last(where: { $0.title == title && $0.start == s }) {
                    created.isLocked = true
                    try app.store.planner.updateBlock(created, start: s, end: e)
                }
            }
        }
        dismiss()
    }
}
