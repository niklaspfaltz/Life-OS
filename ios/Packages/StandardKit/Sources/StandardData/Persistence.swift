import Foundation
import SwiftData
import StandardCore

/// Version 1 of the schema. Never change a released version's models in place: add a new
/// version with a stage in `StandardMigrationPlan` instead.
public enum StandardSchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    public static var models: [any PersistentModel.Type] { StandardSchema.modelsV1 }
}

/// Version 2: the user's own modules (`CustomModule`, `CustomEntry`). Only new entities, so the
/// migration is lightweight and every existing record stays as it is.
public enum StandardSchemaV2: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    public static var models: [any PersistentModel.Type] { StandardSchema.modelsV2 }
}

/// Version 3: task time frames (`TaskWindow`). Again only a new entity.
public enum StandardSchemaV3: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }
    public static var models: [any PersistentModel.Type] { StandardSchema.modelsV3 }
}

/// Version 4: the free-time log (`FreeTimeEntry`). Only a new entity.
public enum StandardSchemaV4: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(4, 0, 0) }
    public static var models: [any PersistentModel.Type] { StandardSchema.modelsV4 }
}

/// Version 5: the handwriting of notes (`NoteDrawing`). Only a new entity.
public enum StandardSchemaV5: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(5, 0, 0) }
    public static var models: [any PersistentModel.Type] { StandardSchema.modelsV5 }
}

public enum StandardMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] {
        [StandardSchemaV1.self, StandardSchemaV2.self, StandardSchemaV3.self, StandardSchemaV4.self, StandardSchemaV5.self]
    }
    public static var stages: [MigrationStage] {
        [.lightweight(fromVersion: StandardSchemaV1.self, toVersion: StandardSchemaV2.self),
         .lightweight(fromVersion: StandardSchemaV2.self, toVersion: StandardSchemaV3.self),
         .lightweight(fromVersion: StandardSchemaV3.self, toVersion: StandardSchemaV4.self),
         .lightweight(fromVersion: StandardSchemaV4.self, toVersion: StandardSchemaV5.self)]
    }
}

/// The schema the app opens: always the newest version.
public typealias StandardSchemaCurrent = StandardSchemaV5

/// How the store was opened, shown in Settings → iCloud.
public enum StorageMode: String, Sendable {
    /// CloudKit private database (the user is signed into iCloud and sync is on).
    case iCloud
    /// Local only: sync is off, the user is not signed into iCloud, or CloudKit failed to open.
    case local
    /// In memory: previews and tests.
    case inMemory
}

public enum StandardContainer {
    /// CloudKit container identifier from Info.plist (`StandardCloudKitContainer`, set in
    /// `ios/Config/Base.xcconfig`). nil disables CloudKit.
    public static var cloudKitContainerIdentifier: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "StandardCloudKitContainer") as? String,
              !value.isEmpty, !value.contains("$(") else { return nil }
        return value
    }

    /// Opens the store. With `cloudSync` it tries the CloudKit private database first and
    /// falls back to a local store at the same location if CloudKit cannot be used, so the
    /// app never loses access to data that is already on the device.
    /// - Parameter url: the store file; the App Group store when nil (tests pass their own).
    public static func make(cloudSync: Bool, inMemory: Bool = false, url: URL? = nil) throws -> (ModelContainer, StorageMode) {
        let schema = Schema(versionedSchema: StandardSchemaCurrent.self)
        if inMemory {
            let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            return (try ModelContainer(for: schema, migrationPlan: StandardMigrationPlan.self, configurations: configuration), .inMemory)
        }
        let url = url ?? storeURL()
        if cloudSync, let identifier = cloudKitContainerIdentifier {
            let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .private(identifier))
            if let container = try? ModelContainer(for: schema, migrationPlan: StandardMigrationPlan.self, configurations: configuration) {
                return (container, .iCloud)
            }
        }
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        return (try ModelContainer(for: schema, migrationPlan: StandardMigrationPlan.self, configurations: configuration), .local)
    }

    /// The SQLite file in the App Group container (Application Support as a fallback).
    public static func storeURL() -> URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: StandardIdentifiersData.appGroup)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("Library/Application Support", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("STANDARD.store")
    }
}

/// App Group identifier as StandardData sees it (StandardShared has the same lookup; kept
/// separate so StandardData does not depend on UI-facing modules).
enum StandardIdentifiersData {
    static var appGroup: String {
        Bundle.main.object(forInfoDictionaryKey: "StandardAppGroup") as? String ?? "group.com.example.standard"
    }
}

/// Idempotent default data and de-duplication of records that CloudKit cannot keep unique.
@MainActor
public enum SeedData {
    /// Creates the built-in collector categories that do not exist yet and merges duplicates
    /// that appear when two devices seed before their first sync.
    public static func ensureDefaults(in context: ModelContext) throws {
        var categories = try context.fetch(FetchDescriptor<CollectorCategory>())
        for (index, builtIn) in BuiltInCollectorCategory.allCases.enumerated() {
            let matches = categories.filter { $0.isBuiltIn && $0.name == builtIn.rawValue }
            if matches.isEmpty {
                let category = CollectorCategory(name: builtIn.rawValue, symbol: builtIn.symbol, isBuiltIn: true, sortOrder: index)
                context.insert(category)
                categories.append(category)
            } else if matches.count > 1 {
                let keeper = matches.min { $0.id.uuidString < $1.id.uuidString }!
                for duplicate in matches where duplicate !== keeper {
                    for item in duplicate.items ?? [] { item.category = keeper }
                    context.delete(duplicate)
                }
            }
        }
        if context.hasChanges { try context.save() }
    }
}
