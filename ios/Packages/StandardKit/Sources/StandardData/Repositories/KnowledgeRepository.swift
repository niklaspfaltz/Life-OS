import Foundation
import SwiftData
import StandardCore

@MainActor
public final class KnowledgeRepository {
    private let changes: ChangeCoordinator
    private var context: ModelContext { changes.context }

    public init(changes: ChangeCoordinator) {
        self.changes = changes
    }

    public func note(id: UUID) -> KnowledgeNote? {
        var descriptor = FetchDescriptor<KnowledgeNote>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    public func notes() -> [KnowledgeNote] {
        (try? context.fetch(FetchDescriptor<KnowledgeNote>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
    }

    public func search(_ text: String, kind: KnowledgeKind? = nil, favoritesOnly: Bool = false) -> [KnowledgeNote] {
        notes().filter { note in
            (kind == nil || note.kind == kind) && (!favoritesOnly || note.isFavorite)
                && TextSearch.matches(text, fields: [note.title, note.body, note.category, note.author, note.source] + note.tags)
        }
    }

    /// Notes this note links to with `[[Title]]`.
    public func links(from note: KnowledgeNote) -> [KnowledgeNote] {
        let all = notes()
        let ids = Set(WikiLinkParser.resolveLinks(in: note.body, notes: all.map(\.snapshot)))
        return all.filter { ids.contains($0.id) && $0.id != note.id }
    }

    public func backlinks(to note: KnowledgeNote) -> [KnowledgeNote] {
        let all = notes()
        let ids = Set(WikiLinkParser.backlinks(to: note.snapshot, in: all.map(\.snapshot)).map(\.id))
        return all.filter { ids.contains($0.id) }
    }

    @discardableResult
    public func create(_ draft: NoteDraft, id: UUID? = nil, category: String? = nil, source: String? = nil,
                       author: String? = nil) throws -> KnowledgeNote {
        let note = KnowledgeNote(title: draft.title.trimmingCharacters(in: .whitespaces), kind: draft.kind)
        if let id { note.id = id }
        note.body = draft.body
        note.tags = draft.tags
        note.category = category
        note.source = source
        note.author = author
        context.insert(note)
        try changes.commit(.knowledge)
        return note
    }

    public func apply(_ patch: NotePatch, to note: KnowledgeNote) throws {
        if let title = patch.title { note.title = title }
        if let body = patch.body { note.body = body }
        if let tags = patch.tags { note.tags = tags }
        if let favorite = patch.isFavorite { note.isFavorite = favorite }
        note.updatedAt = Date()
        try changes.commit(.knowledge)
    }

    public func saveEdits(to note: KnowledgeNote) throws {
        note.updatedAt = Date()
        try changes.commit(.knowledge)
    }

    public func delete(_ note: KnowledgeNote) throws {
        context.delete(note)
        try changes.commit(.knowledge)
    }
}
