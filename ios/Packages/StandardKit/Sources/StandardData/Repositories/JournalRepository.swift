import Foundation
import SwiftData
import StandardCore

@MainActor
public final class JournalRepository {
    private let changes: ChangeCoordinator
    private var context: ModelContext { changes.context }
    public var calendar: Calendar

    public init(changes: ChangeCoordinator, calendar: Calendar = .current) {
        self.changes = changes
        self.calendar = calendar
    }

    public func entry(id: UUID) -> JournalEntry? {
        var descriptor = FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    public func entries() -> [JournalEntry] {
        (try? context.fetch(FetchDescriptor<JournalEntry>(sortBy: [SortDescriptor(\.day, order: .reverse),
                                                                   SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
    }

    public func entries(on day: Date) -> [JournalEntry] {
        let start = calendar.startOfDay(for: day)
        let end = DayMath.addDays(1, to: start, calendar: calendar)
        return (try? context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.day >= start && $0.day < end },
                                                                  sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    public func search(_ search: JournalSearch) -> [JournalEntry] {
        let models = entries()
        let byID = Dictionary(models.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return search.apply(models.map(\.snapshot), calendar: calendar).compactMap { byID[$0.id] }
    }

    public func writingStreak(today: Date = Date()) -> Int {
        JournalStatistics.writingStreak(entryDays: entries().map(\.day), today: today, calendar: calendar)
    }

    @discardableResult
    public func create(_ draft: JournalDraft, id: UUID? = nil, reflection: String = "", linkedRefs: [EntityRef] = []) throws -> JournalEntry {
        let entry = JournalEntry(day: calendar.startOfDay(for: draft.day))
        if let id { entry.id = id }
        entry.title = draft.title ?? ""
        entry.body = draft.body
        entry.mood = draft.mood
        entry.gratitude = draft.gratitude.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        entry.tags = draft.tags
        entry.reflection = reflection
        entry.linkedRefs = linkedRefs.map(\.stringValue)
        context.insert(entry)
        try changes.commit(.journal)
        return entry
    }

    public func apply(_ patch: JournalPatch, to entry: JournalEntry) throws {
        if let title = patch.title { entry.title = title }
        if let body = patch.body { entry.body = body }
        if let mood = patch.mood { entry.mood = mood }
        if let tags = patch.tags { entry.tags = tags }
        entry.updatedAt = Date()
        try changes.commit(.journal)
    }

    public func saveEdits(to entry: JournalEntry) throws {
        entry.day = calendar.startOfDay(for: entry.day)
        entry.gratitude = entry.gratitude.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        entry.updatedAt = Date()
        try changes.commit(.journal)
    }

    public func addPhoto(_ data: Data, to entry: JournalEntry) throws {
        let photo = JournalPhoto(imageData: data)
        photo.entry = entry
        context.insert(photo)
        entry.updatedAt = Date()
        try changes.commit(.journal)
    }

    public func deletePhoto(_ photo: JournalPhoto) throws {
        photo.entry?.updatedAt = Date()
        context.delete(photo)
        try changes.commit(.journal)
    }

    public func delete(_ entry: JournalEntry) throws {
        context.delete(entry)
        try changes.commit(.journal)
    }
}
