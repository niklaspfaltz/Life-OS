import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// "Plan my day": suggests time blocks for open tasks around fixed appointments
/// (StandardCore `DayPlanner`). Nothing changes until the user applies the plan.
struct PlanDaySheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let day: Date
    let events: [AgendaEvent]

    @State private var suggestion: DayPlanSuggestion?
    @State private var excluded: Set<UUID> = []
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let suggestion {
                    Section {
                        StatRow {
                            StatTile("Load", value: suggestion.load.level.title)
                            StatTile("Free", value: DurationText.hoursMinutes(Double(suggestion.load.freeMinutes) * 60))
                        }
                    }
                    Section {
                        if suggestion.blocks.isEmpty {
                            Text("No open time for tasks in your working hours.").foregroundStyle(StandardColor.textSecondary)
                        }
                        ForEach(suggestion.blocks) { block in
                            HStack(spacing: StandardSpacing.s) {
                                Text(DayText.timeRange(block.interval.start, block.interval.end))
                                    .font(StandardFont.footnote.monospacedDigit()).foregroundStyle(StandardColor.textSecondary)
                                    .frame(width: 110, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(block.title).font(StandardFont.callout)
                                    if let id = block.taskID, suggestion.estimatedTaskIDs.contains(id) {
                                        Text("Estimated duration").font(StandardFont.caption).foregroundStyle(StandardColor.textTertiary)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("Suggested blocks")
                            .sectionText()
                    } footer: {
                        Text("Appointments are never moved. Tasks without an estimate get \(app.preferences.planner.settings.defaultEstimateMinutes) minutes.")
                            .sectionText()
                    }
                    if !suggestion.unscheduled.isEmpty {
                        Section {
                            ForEach(suggestion.unscheduled) { task in Text(task.title).foregroundStyle(StandardColor.textSecondary) }
                        } header: { Text("Did not fit").sectionText() }
                    }
                    Section {
                        ForEach(candidates()) { task in
                            Toggle(task.title, isOn: Binding(get: { !excluded.contains(task.id) }, set: { include in
                                if include { excluded.remove(task.id) } else { excluded.insert(task.id) }
                                compute()
                            }))
                        }
                    } header: { Text("Tasks considered").sectionText() }
                } else {
                    LoadingStateView()
                }
            }
            .navigationTitle("Plan \(DayText.relative(day))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") { apply() }.disabled(suggestion?.blocks.isEmpty ?? true)
                }
            }
            .errorAlert($error)
            .onAppear(perform: compute)
        }
    }

    private func candidates() -> [PlannableTask] {
        let calendar = app.store.planner.calendar
        let dayEnd = DayMath.addDays(1, to: calendar.startOfDay(for: day), calendar: calendar)
        let open = app.store.tasks.snapshots(of: app.store.tasks.openTasks()).filter { task in
            // Not before its time frame starts; inside it, it can be planned on any day.
            guard task.hasStarted(on: day, calendar: calendar) else { return false }
            if task.isInWindow(on: day, calendar: calendar) { return true }
            if let due = task.dueDate { return due < dayEnd }
            return task.priority >= .medium
        }
        return DayPlanner.prioritize(open.map(PlannableTask.init), day: day, calendar: calendar)
    }

    private func compute() {
        let calendar = app.store.planner.calendar
        let window = app.preferences.workWindow(on: day, calendar: calendar)
        let locked = (app.store.planner.plan(for: day)?.sortedBlocks ?? []).filter(\.isLocked)
        var fixed = events.map {
            SchedulableItem(id: $0.id, title: $0.title, interval: $0.interval, source: $0.source == .apple ? .externalEvent : .standardEvent, isFixed: true)
        }
        fixed += locked.map {
            SchedulableItem(id: $0.id.uuidString, title: $0.title, interval: DateInterval(start: $0.start, end: max($0.end, $0.start)), source: .timeBlock, isFixed: true)
        }
        let tasks = candidates().filter { !excluded.contains($0.id) }
        suggestion = DayPlanner.suggest(window: window, fixed: fixed, tasks: tasks, settings: app.preferences.planner.settings,
                                        now: Date(), calendar: calendar)
    }

    private func apply() {
        guard let suggestion else { return }
        let locked = (app.store.planner.plan(for: day)?.sortedBlocks ?? []).filter(\.isLocked)
        let keep = locked.map { PlannedBlock(title: $0.title, interval: DateInterval(start: $0.start, end: max($0.end, $0.start)), kind: $0.kind, taskID: $0.taskID) }
        perform($error) {
            let plan = try app.store.planner.setPlan(day: day, blocks: keep + suggestion.blocks, notes: nil, source: "planner", replaceExisting: true)
            for block in plan.blocks ?? [] where keep.contains(where: { $0.title == block.title && $0.interval.start == block.start }) {
                block.isLocked = true
            }
            if !locked.isEmpty { try app.store.changes.commit(.plans) }
            Haptics.success()
            dismiss()
        }
    }
}
