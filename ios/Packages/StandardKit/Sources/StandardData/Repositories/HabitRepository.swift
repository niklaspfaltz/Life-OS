import Foundation
import SwiftData
import StandardCore

@MainActor
public final class HabitRepository {
    private let changes: ChangeCoordinator
    private var context: ModelContext { changes.context }
    public var calendar: Calendar

    public init(changes: ChangeCoordinator, calendar: Calendar = .current) {
        self.changes = changes
        self.calendar = calendar
    }

    public func habit(id: UUID) -> Habit? {
        var descriptor = FetchDescriptor<Habit>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    public func habits(includeArchived: Bool = false) -> [Habit] {
        let all = (try? context.fetch(FetchDescriptor<Habit>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt)]))) ?? []
        return includeArchived ? all : all.filter { !$0.isArchived }
    }

    /// Habits scheduled for `day` (weekly-count habits are always shown).
    public func habits(scheduledOn day: Date) -> [Habit] {
        habits().filter { $0.schedule.isScheduled(on: day, calendar: calendar) }
    }

    public func streak(for habit: Habit, today: Date = Date()) -> HabitStreak {
        HabitStreakCalculator.streak(for: habit.snapshot, today: today, calendar: calendar)
    }

    @discardableResult
    public func create(_ draft: HabitDraft, id: UUID? = nil, symbol: String? = nil, colorHex: String? = nil,
                       reminderMinutesAfterMidnight: Int? = nil) throws -> Habit {
        let habit = Habit(name: draft.name.trimmingCharacters(in: .whitespaces), schedule: draft.schedule, routine: draft.routine)
        if let id { habit.id = id }
        habit.category = draft.category
        if let symbol { habit.symbol = symbol }
        habit.colorHex = colorHex
        habit.reminderMinutesAfterMidnight = reminderMinutesAfterMidnight
        habit.sortOrder = habits(includeArchived: true).count
        context.insert(habit)
        try changes.commit(.habits)
        return habit
    }

    public func apply(_ patch: HabitPatch, to habit: Habit) throws {
        if let name = patch.name { habit.name = name }
        if let schedule = patch.schedule { habit.schedule = schedule }
        if let routine = patch.routine { habit.routine = routine }
        if let archived = patch.isArchived { habit.isArchived = archived }
        habit.updatedAt = Date()
        try changes.commit(.habits)
    }

    public func saveEdits(to habit: Habit) throws {
        habit.updatedAt = Date()
        try changes.commit(.habits)
    }

    /// Checks a habit off for `day`, or un-checks it. Returns the new state.
    @discardableResult
    public func toggle(_ habit: Habit, on day: Date = Date()) throws -> Bool {
        let done = !habit.isDone(on: day, calendar: calendar)
        try setDone(habit, done, on: day)
        return done
    }

    public func setDone(_ habit: Habit, _ done: Bool, on day: Date) throws {
        let dayStart = calendar.startOfDay(for: day)
        let existing = (habit.completions ?? []).filter { calendar.isDate($0.day, inSameDayAs: dayStart) }
        if done, existing.isEmpty {
            let completion = HabitCompletion(day: dayStart)
            completion.habit = habit
            context.insert(completion)
        } else if !done {
            for completion in existing { context.delete(completion) }
        }
        habit.updatedAt = Date()
        try changes.commit(.habits)
    }

    public func setArchived(_ habit: Habit, _ archived: Bool) throws {
        habit.isArchived = archived
        habit.updatedAt = Date()
        try changes.commit(.habits)
    }

    public func move(fromOffsets source: IndexSet, toOffset destination: Int) throws {
        var ordered = habits()
        let moving = source.sorted().map { ordered[$0] }
        let removedBefore = source.filter { $0 < destination }.count
        ordered = ordered.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        ordered.insert(contentsOf: moving, at: min(max(0, destination - removedBefore), ordered.count))
        for (index, habit) in ordered.enumerated() { habit.sortOrder = index }
        try changes.commit(.habits)
    }

    public func delete(_ habit: Habit) throws {
        context.delete(habit)
        try changes.commit(.habits)
    }

    /// CloudKit cannot enforce one completion per habit and day; two devices checking off
    /// the same habit offline produce duplicates. Keep the earliest, delete the rest.
    public func normalizeCompletions() throws {
        var changed = false
        for habit in habits(includeArchived: true) {
            let grouped = Dictionary(grouping: habit.completions ?? []) { DayMath.dayKey($0.day, calendar: calendar) }
            for (_, completions) in grouped where completions.count > 1 {
                let sorted = completions.sorted { $0.completedAt < $1.completedAt }
                for duplicate in sorted.dropFirst() { context.delete(duplicate) }
                changed = true
            }
        }
        if changed { try changes.commit(.habits) }
    }
}
