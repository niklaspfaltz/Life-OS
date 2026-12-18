import Foundation
import SwiftData
import StandardCore

/// The free-time log: what the user did in their free time and for how long, one entry per
/// activity and day. The rules (names, times, a day's 24 hours, joining two entries of one
/// activity) are `FreeTimeLog` in StandardCore; this applies their result.
@MainActor
public final class FreeTimeRepository {
    private let changes: ChangeCoordinator
    private var context: ModelContext { changes.context }
    public var calendar: Calendar

    public init(changes: ChangeCoordinator, calendar: Calendar) {
        self.changes = changes
        self.calendar = calendar
    }

    /// Entries of the days in `range` (all when nil), oldest first.
    public func entries(in range: DateInterval? = nil) -> [FreeTimeEntry] {
        let descriptor = FetchDescriptor<FreeTimeEntry>(sortBy: [SortDescriptor(\.day), SortDescriptor(\.createdAt)])
        let all = (try? context.fetch(descriptor)) ?? []
        guard let range else { return all }
        return all.filter { $0.day >= range.start && $0.day < range.end }
    }

    /// Entries of the week (Monday to Sunday) containing `date` and of the week before.
    public func entries(forWeekOf date: Date) -> [FreeTimeEntry] {
        let monday = FreeTimeWeek.monday(of: date, calendar: calendar)
        return entries(in: DateInterval(start: DayMath.addDays(-7, to: monday, calendar: calendar),
                                        end: DayMath.addDays(7, to: monday, calendar: calendar)))
    }

    public func entries(on day: Date) -> [FreeTimeEntry] {
        entries(in: DayMath.dayInterval(containing: day, calendar: calendar))
    }

    /// Keys (`FreeTimeLog.key`) of the activities logged in the last `days` days.
    public func activityKeys(lastDays days: Int, now: Date = Date()) -> Set<String> {
        let start = DayMath.addDays(-days, to: calendar.startOfDay(for: now), calendar: calendar)
        return Set(entries(in: DateInterval(start: start, end: .distantFuture)).map { FreeTimeLog.key($0.activity) })
    }

    /// Adds time to a day: to the activity's entry if the day has one, else to a new entry
    /// (with `id` when given: the id Claude's command was promised). Returns the entry's id.
    @discardableResult
    public func add(_ activity: String, minutes: Int, on day: Date, id: UUID? = nil, now: Date = Date()) throws -> UUID {
        let edits = try FreeTimeLog.add(activity, minutes: minutes, to: entries(on: day).map(\.snapshot))
        let newID = id ?? UUID()
        try apply(edits, on: day, now: now, insertIDs: [newID])
        return edits.updates.first?.id ?? newID
    }

    /// Changes an entry; renamed to another activity of its day, the two become one.
    public func edit(_ entry: FreeTimeEntry, activity: String, minutes: Int, now: Date = Date()) throws {
        let day = entry.day
        let edits = try FreeTimeLog.edit(entry.id, activity: activity, minutes: minutes, in: entries(on: day).map(\.snapshot))
        try apply(edits, on: day, now: now)
    }

    public func delete(_ entry: FreeTimeEntry) throws {
        context.delete(entry)
        try changes.commit(.freeTime)
    }

    /// Applies changes worked out for one day. Checks everything first, so either all of
    /// them are saved or none. New entries take `insertIDs` in order, then fresh ids.
    public func apply(_ edits: FreeTimeChanges, on day: Date, now: Date = Date(), insertIDs: [UUID] = []) throws {
        guard !edits.isEmpty else { return }
        let start = calendar.startOfDay(for: day)
        let existing = entries(on: start)
        let byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard edits.updates.allSatisfy({ byID[$0.id] != nil }) else {
            throw FreeTimeError("An entry of this day changed in the meantime. Try again.")
        }
        for update in edits.updates {
            try FreeTimeLog.validate(minutes: update.minutes)
            _ = try FreeTimeLog.validatedActivity(update.activity)
        }
        for insert in edits.inserts {
            try FreeTimeLog.validate(minutes: insert.minutes)
            _ = try FreeTimeLog.validatedActivity(insert.activity)
        }
        try FreeTimeLog.checkDay(totalMinutes: edits.dayTotal(logged: existing.map(\.snapshot)))
        for update in edits.updates {
            guard let entry = byID[update.id] else { continue }
            entry.activity = update.activity
            entry.minutes = update.minutes
            entry.updatedAt = now
        }
        for id in edits.deletions {
            if let entry = byID[id] { context.delete(entry) }
        }
        for (index, insert) in edits.inserts.enumerated() {
            let id = index < insertIDs.count ? insertIDs[index] : UUID()
            context.insert(FreeTimeEntry(id: id, day: start, activity: insert.activity, minutes: insert.minutes, now: now))
        }
        try changes.commit(.freeTime)
    }
}
