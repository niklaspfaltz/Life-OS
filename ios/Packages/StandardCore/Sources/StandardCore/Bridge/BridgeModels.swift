import Foundation

/// Wire contract between the app and the backend bridge (`/v1/bridge`).
/// Keep in sync with `backend/src/bridge/types.ts`.

/// A compact record of an entity the user allowed external Claude clients to read.
public struct BridgeRecord: Codable, Hashable, Sendable {
    public var module: AIModule
    public var kind: EntityKind
    public var id: String
    public var updatedAt: Date
    /// Tool-facing representation (titles, dates, …). Never contains photos or secrets.
    public var payload: JSONValue

    public init(module: AIModule, kind: EntityKind, id: String, updatedAt: Date, payload: JSONValue) {
        self.module = module
        self.kind = kind
        self.id = id
        self.updatedAt = updatedAt
        self.payload = payload
    }
}

/// Upload of mirror changes for one or more modules.
public struct BridgeUpload: Codable, Hashable, Sendable {
    /// Modules whose mirror is replaced entirely by `records` (full sync of that module).
    public var replaceModules: [AIModule]
    public var upserts: [BridgeRecord]
    public var deletions: [EntityRef]
    public var timeZoneIdentifier: String

    public init(replaceModules: [AIModule] = [], upserts: [BridgeRecord] = [], deletions: [EntityRef] = [], timeZoneIdentifier: String) {
        self.replaceModules = replaceModules
        self.upserts = upserts
        self.deletions = deletions
        self.timeZoneIdentifier = timeZoneIdentifier
    }
}

/// A write requested by an external Claude client, queued on the server for the app.
public struct BridgeCommand: Codable, Hashable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable { case pending, applied, rejected, awaitingUser }

    public var id: String
    public var toolName: String
    public var module: AIModule
    public var access: AIAccess
    public var arguments: [String: JSONValue]
    /// Server-assigned id of the entity the command creates (so the mirror and the device agree).
    public var assignedEntityID: String?
    public var clientName: String
    public var createdAt: Date
    public var status: Status

    public init(id: String, toolName: String, module: AIModule, access: AIAccess, arguments: [String: JSONValue],
                assignedEntityID: String?, clientName: String, createdAt: Date, status: Status) {
        self.id = id
        self.toolName = toolName
        self.module = module
        self.access = access
        self.arguments = arguments
        self.assignedEntityID = assignedEntityID
        self.clientName = clientName
        self.createdAt = createdAt
        self.status = status
    }
}

/// The app's acknowledgement of a command.
public struct BridgeCommandAck: Codable, Hashable, Sendable {
    public var commandID: String
    public var status: BridgeCommand.Status
    public var message: String?

    public init(commandID: String, status: BridgeCommand.Status, message: String? = nil) {
        self.commandID = commandID
        self.status = status
        self.message = message
    }
}

public enum BridgeJSON {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
            if let date = try? Date(text, strategy: Date.ISO8601FormatStyle()) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid date \(text)")
        }
        return decoder
    }
}
