import Foundation
import SwiftData
import StandardCore

/// The user's own modules and their entries. Every change to a module's definition is kept in
/// its history (`CustomModuleRevision`), so the newest change can always be undone.
@MainActor
public final class CustomModuleRepository {
    private let changes: ChangeCoordinator
    private var context: ModelContext { changes.context }
    public var calendar: Calendar

    public init(changes: ChangeCoordinator, calendar: Calendar = .current) {
        self.changes = changes
        self.calendar = calendar
    }

    // MARK: Modules

    /// All modules in the user's order.
    public func modules() -> [CustomModule] {
        let all = (try? context.fetch(FetchDescriptor<CustomModule>())) ?? []
        return all.sorted { ($0.sortOrder, $0.createdAt, $0.id.uuidString) < ($1.sortOrder, $1.createdAt, $1.id.uuidString) }
    }

    public func homeModules() -> [CustomModule] {
        modules().filter { $0.definition.showOnHome }
    }

    public func module(id: UUID) -> CustomModule? {
        var descriptor = FetchDescriptor<CustomModule>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    @discardableResult
    public func create(_ definition: CustomModuleDefinition, id: UUID? = nil, source: CustomModuleRevision.Source,
                       now: Date = Date()) throws -> CustomModule {
        let definition = definition.normalized()
        try definition.validate()
        if let id, module(id: id) != nil { throw ToolWriteError("A module with this id already exists.") }
        let module = CustomModule(definition: definition, sortOrder: (modules().map(\.sortOrder).max() ?? -1) + 1)
        if let id { module.id = id }
        module.createdAt = now
        module.updatedAt = now
        let summary = CustomModuleChanges.describe(from: nil, to: definition).joined(separator: " · ")
        module.history = [CustomModuleRevision(date: now, summary: summary, source: source, previous: nil)]
        context.insert(module)
        try changes.commit(.custom)
        return module
    }

    /// Replaces the definition and records the one before, so the change can be undone.
    /// A field keeps its type: to track something else, remove the field and add a new one.
    public func update(_ module: CustomModule, to definition: CustomModuleDefinition, source: CustomModuleRevision.Source,
                       now: Date = Date()) throws {
        let old = module.definition
        var new = definition.normalized()
        for field in new.fields {
            if let before = old.field(field.id) ?? old.removedFields.first(where: { $0.id == field.id }), before.type != field.type {
                throw ToolWriteError("The type of field “\(field.name)” cannot change.")
            }
        }
        // Fields that disappear keep their values and can be restored with the same id.
        let kept = Set(new.fields.map(\.id))
        for field in old.fields where !kept.contains(field.id) && !new.removedFields.contains(where: { $0.id == field.id }) {
            new.removedFields.append(field)
        }
        new.removedFields.removeAll { kept.contains($0.id) }
        try new.validate()
        guard new != old else { return }
        let summary = CustomModuleChanges.describe(from: old, to: new).joined(separator: " · ")
        module.history = CustomModuleRevision.appending(CustomModuleRevision(date: now, summary: summary, source: source, previous: old),
                                                        to: module.history)
        module.definition = new
        module.updatedAt = now
        try changes.commit(.custom)
    }

    /// Whether the newest change can be undone here (undoing the creation means deleting the module).
    public func canUndo(_ module: CustomModule) -> Bool {
        module.history.last?.previous != nil
    }

    /// Restores the definition before the newest change.
    public func undoLastChange(of module: CustomModule, now: Date = Date()) throws {
        var history = module.history
        guard let last = history.popLast(), let previous = last.previous else {
            throw ToolWriteError("There is no change to undo. To remove the module, delete it.")
        }
        module.definition = previous
        module.history = history
        module.updatedAt = now
        try changes.commit(.custom)
    }

    /// Deletes the module and all its entries.
    public func delete(_ module: CustomModule) throws {
        context.delete(module)
        try changes.commit(.custom)
    }

    /// Reorders the modules (`ordered` is the complete new order).
    public func reorder(_ ordered: [CustomModule]) throws {
        for (index, module) in ordered.enumerated() where module.sortOrder != index {
            module.sortOrder = index
        }
        try changes.commit(.custom)
    }

    // MARK: Entries

    /// Entries of a module, newest first.
    public func entries(of module: CustomModule) -> [CustomEntry] {
        (module.entries ?? []).sorted { ($0.date, $0.id.uuidString) > ($1.date, $1.id.uuidString) }
    }

    public func entry(id: UUID) -> CustomEntry? {
        var descriptor = FetchDescriptor<CustomEntry>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    @discardableResult
    public func addEntry(to module: CustomModule, date: Date, values: [String: JSONValue], note: String, id: UUID? = nil,
                         now: Date = Date()) throws -> CustomEntry {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let stored = try CustomEntryValidator.validate(values, definition: module.definition, note: note)
        if let id, entry(id: id) != nil { throw ToolWriteError("An entry with this id already exists.") }
        let entry = CustomEntry(date: date, values: stored, note: note)
        if let id { entry.id = id }
        entry.createdAt = now
        entry.updatedAt = now
        entry.module = module
        context.insert(entry)
        try changes.commit(.custom)
        return entry
    }

    /// Merges `values` into the entry (an explicit null removes a value) and replaces the
    /// date and note when given. Values of removed fields stay.
    public func updateEntry(_ entry: CustomEntry, date: Date? = nil, values: [String: JSONValue], note: String? = nil,
                            now: Date = Date()) throws {
        guard let module = entry.module else { throw ToolWriteError("This entry no longer belongs to a module.") }
        let newNote = note.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? entry.note
        let stored = try CustomEntryValidator.validate(values, definition: module.definition, existing: entry.values, note: newNote)
        if let date { entry.date = date }
        entry.values = stored
        entry.note = newNote
        entry.updatedAt = now
        try changes.commit(.custom)
    }

    /// Replaces all values of the entry (the editor shows every current field).
    public func replaceEntry(_ entry: CustomEntry, date: Date, values: [String: JSONValue], note: String,
                             now: Date = Date()) throws {
        guard let module = entry.module else { throw ToolWriteError("This entry no longer belongs to a module.") }
        let definition = module.definition
        var input = values
        for field in definition.fields where input[field.id] == nil && entry.values[field.id] != nil {
            input[field.id] = .null
        }
        try updateEntry(entry, date: date, values: input, note: note, now: now)
    }

    public func deleteEntry(_ entry: CustomEntry) throws {
        context.delete(entry)
        try changes.commit(.custom)
    }
}
