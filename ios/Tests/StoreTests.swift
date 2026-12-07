import Foundation
import SwiftData
import XCTest
import StandardCore
import StandardData

/// SwiftData behaviour that cannot run on Linux: the store migration and the user's own
/// modules (history, undo, deletion with their entries).
final class StoreTests: XCTestCase {
    /// How builds before schema version 2 opened the store.
    private enum VersionOnePlan: SchemaMigrationPlan {
        static var schemas: [any VersionedSchema.Type] { [StandardSchemaV1.self] }
        static var stages: [MigrationStage] { [] }
    }

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private static let water = CustomModuleDefinition.make(
        name: "Water", symbol: "drop.fill",
        fields: [CustomField(id: "amount_ml", name: "Amount", type: .number, unit: "ml", minimum: 0)])

    /// A store written by an earlier build opens with the current schema, keeps its records
    /// and takes the new kinds of records.
    @MainActor
    func testVersionOneStoreOpensAndKeepsItsData() throws {
        let url = directory.appendingPathComponent("STANDARD.store")
        do {
            let schema = Schema(versionedSchema: StandardSchemaV1.self)
            let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, migrationPlan: VersionOnePlan.self, configurations: configuration)
            let context = ModelContext(container)
            context.insert(TaskItem(title: "Written before the update"))
            try context.save()
        }

        let (container, mode) = try StandardContainer.make(cloudSync: false, url: url)
        XCTAssertEqual(mode, .local)
        let store = DataStore(container: container, storageMode: mode)
        XCTAssertEqual(store.tasks.allTasks().map(\.title), ["Written before the update"])

        let module = try store.custom.create(Self.water, source: .user)
        try store.custom.addEntry(to: module, date: Date(), values: ["amount_ml": .number(250)], note: "")
        XCTAssertEqual(store.custom.modules().map(\.definition.name), ["Water"])
        XCTAssertEqual(store.custom.entries(of: module).count, 1)
    }

    @MainActor
    func testModuleChangesAreRecordedAndCanBeUndone() throws {
        let store = try DataStore.inMemory()
        let module = try store.custom.create(Self.water, source: .claude)
        XCTAssertFalse(store.custom.canUndo(module), "Undoing the creation means deleting the module")

        var withGoal = module.definition
        withGoal.dailyGoal = 2000
        withGoal.fields.append(CustomField(id: "where", name: "Where", type: .text))
        try store.custom.update(module, to: withGoal, source: .user)
        XCTAssertEqual(module.history.count, 2)
        XCTAssertEqual(module.history.last?.source, .user)

        // Removing a field keeps it, so its values stay and it can come back.
        var withoutPlace = module.definition
        withoutPlace.fields.removeAll { $0.id == "where" }
        try store.custom.update(module, to: withoutPlace, source: .user)
        XCTAssertEqual(module.definition.removedFields.map(\.id), ["where"])

        var changedType = module.definition
        changedType.fields.append(CustomField(id: "where", name: "Where", type: .number))
        XCTAssertThrowsError(try store.custom.update(module, to: changedType, source: .user))

        try store.custom.undoLastChange(of: module)
        XCTAssertEqual(module.definition.fields.map(\.id), ["amount_ml", "where"])
        try store.custom.undoLastChange(of: module)
        XCTAssertNil(module.definition.dailyGoal)
        XCTAssertFalse(store.custom.canUndo(module))
    }

    @MainActor
    func testEntriesAreValidatedAndDeletedWithTheirModule() throws {
        let store = try DataStore.inMemory()
        let module = try store.custom.create(Self.water, source: .user)
        XCTAssertThrowsError(try store.custom.addEntry(to: module, date: Date(), values: ["amount_ml": .number(-1)], note: ""))
        XCTAssertThrowsError(try store.custom.addEntry(to: module, date: Date(), values: ["glasses": .number(2)], note: ""))

        let entry = try store.custom.addEntry(to: module, date: Date(), values: ["amount_ml": .number(250)], note: "")
        try store.custom.updateEntry(entry, values: ["amount_ml": .number(300)], note: "After the run")
        XCTAssertEqual(entry.values["amount_ml"], .number(300))
        XCTAssertEqual(entry.note, "After the run")

        let resolver = store.resolver
        XCTAssertEqual(resolver.title(of: EntityRef(kind: .customModule, id: module.id)), "Water")
        try resolver.delete(EntityRef(kind: .customModule, id: module.id))
        XCTAssertTrue(store.custom.modules().isEmpty)
        XCTAssertEqual(try store.context.fetchCount(FetchDescriptor<CustomEntry>()), 0)
    }
}
