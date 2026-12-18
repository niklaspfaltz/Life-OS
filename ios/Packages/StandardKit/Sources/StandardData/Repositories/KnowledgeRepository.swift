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

    /// Finds notes by their text, including the text recognised in their handwriting.
    public func search(_ text: String, kind: KnowledgeKind? = nil, favoritesOnly: Bool = false) -> [KnowledgeNote] {
        let handwriting = recognizedHandwriting()
        return notes().filter { note in
            (kind == nil || note.kind == kind) && (!favoritesOnly || note.isFavorite)
                && TextSearch.matches(text, fields: [note.title, note.body, note.category, note.author, note.source, handwriting[note.id]] + note.tags)
        }
    }

    // MARK: Handwriting

    /// The handwriting of a note (the newest, should iCloud have brought two).
    public func drawing(forNote id: UUID) -> NoteDrawing? {
        var descriptor = FetchDescriptor<NoteDrawing>(predicate: #Predicate { $0.noteID == id },
                                                      sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// Note id → the text recognised in its handwriting, for every note that has some.
    public func recognizedHandwriting() -> [UUID: String] {
        let drawings = (try? context.fetch(FetchDescriptor<NoteDrawing>(sortBy: [SortDescriptor(\.updatedAt)]))) ?? []
        var result: [UUID: String] = [:]
        for drawing in drawings { result[drawing.noteID] = drawing.recognizedText }
        return result
    }

    /// Ids of the notes that have handwriting.
    public func notesWithHandwriting() -> Set<UUID> {
        Set(((try? context.fetch(FetchDescriptor<NoteDrawing>())) ?? []).map(\.noteID))
    }

    /// Creates a note that starts with handwriting.
    @discardableResult
    public func createHandwritten(title: String, kind: KnowledgeKind = .note, drawing data: Data, pageWidth: Double,
                                  paper: NotePaper, now: Date = Date()) throws -> KnowledgeNote {
        let note = KnowledgeNote(title: HandwrittenNote.title(typed: title), kind: kind)
        note.createdAt = now
        note.updatedAt = now
        context.insert(note)
        let drawing = NoteDrawing(noteID: note.id, pageWidth: pageWidth, paper: paper, now: now)
        drawing.drawingData = data
        context.insert(drawing)
        try changes.commit(.knowledge)
        return note
    }

    /// Saves the handwriting of a note, adding it the first time. Keeps the page width the
    /// note was first written at.
    @discardableResult
    public func saveHandwriting(_ data: Data, pageWidth: Double, paper: NotePaper, to note: KnowledgeNote,
                                now: Date = Date()) throws -> NoteDrawing {
        let drawing: NoteDrawing
        if let existing = self.drawing(forNote: note.id) {
            drawing = existing
            if drawing.pageWidth <= 0 { drawing.pageWidth = pageWidth }
        } else {
            drawing = NoteDrawing(noteID: note.id, pageWidth: pageWidth, paper: paper, now: now)
            context.insert(drawing)
        }
        drawing.drawingData = data
        drawing.paper = paper
        drawing.updatedAt = now
        note.updatedAt = now
        try changes.commit(.knowledge)
        return drawing
    }

    /// Stores what the device recognised in a note's handwriting and, for a note still called
    /// "Handwritten note", takes its first line as the title.
    public func setRecognizedText(_ text: String, forNote id: UUID) throws {
        guard let drawing = drawing(forNote: id) else { return }
        var changed = false
        if drawing.recognizedText != text {
            drawing.recognizedText = text
            changed = true
        }
        if let note = note(id: id), let title = HandwrittenNote.suggestedTitle(current: note.title, recognized: text) {
            note.title = title
            changed = true
        }
        if changed { try changes.commit(.knowledge) }
    }

    /// Removes a note's handwriting and keeps the note.
    public func removeHandwriting(from note: KnowledgeNote) throws {
        deleteDrawings(ofNote: note.id)
        note.updatedAt = Date()
        try changes.commit(.knowledge)
    }

    /// Deletes the handwriting of a note without saving; the caller commits.
    public func deleteDrawings(ofNote id: UUID) {
        let drawings = (try? context.fetch(FetchDescriptor<NoteDrawing>(predicate: #Predicate { $0.noteID == id }))) ?? []
        for drawing in drawings { context.delete(drawing) }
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
        deleteDrawings(ofNote: note.id)
        context.delete(note)
        try changes.commit(.knowledge)
    }
}
