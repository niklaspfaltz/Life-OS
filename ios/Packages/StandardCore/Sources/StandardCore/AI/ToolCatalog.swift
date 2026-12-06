import Foundation

/// One Claude tool, as declared in `shared/tool-catalog.json`.
public struct ToolDefinition: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    /// nil for tools whose module depends on an argument (`request_deletion`).
    public var module: AIModule?
    public var access: AIAccess
    public var description: String
    public var inputSchema: JSONValue

    public var id: String { name }
}

/// The catalog of every tool Claude may call, shared by the in-app assistant and the MCP server.
public struct ToolCatalog: Codable, Hashable, Sendable {
    public var version: Int
    public var modules: [AIModule]
    /// Entity type (as used by `request_deletion`) → module.
    public var entityModules: [String: AIModule]
    public var tools: [ToolDefinition]

    public enum LoadError: Error { case resourceMissing }

    /// The catalog bundled with StandardCore.
    public static func bundled() throws -> ToolCatalog {
        guard let url = Bundle.module.url(forResource: "tool-catalog", withExtension: "json") else {
            throw LoadError.resourceMissing
        }
        return try decode(Data(contentsOf: url))
    }

    public static func decode(_ data: Data) throws -> ToolCatalog {
        try JSONDecoder().decode(ToolCatalog.self, from: data)
    }

    public func tool(named name: String) -> ToolDefinition? {
        tools.first { $0.name == name }
    }

    /// Resolves the module a call touches (static, or from the `entityType` argument).
    public func module(for tool: ToolDefinition, arguments: [String: JSONValue]) -> AIModule? {
        if let module = tool.module { return module }
        guard let entityType = arguments["entityType"]?.stringValue else { return nil }
        return entityModules[entityType]
    }

    /// Tools Claude may be offered under the given permissions.
    public func availableTools(for permissions: ClaudePermissions) -> [ToolDefinition] {
        tools.filter { tool in
            if let module = tool.module { return permissions.level(for: module).allows(tool.access) }
            // Deletion requests: offered when at least one module allows writes.
            return AIModule.allCases.contains { permissions.level(for: $0).allows(.delete) }
        }
    }

    private enum CodingKeys: String, CodingKey { case version, modules, entityModules, tools }

    public init(version: Int, modules: [AIModule], entityModules: [String: AIModule], tools: [ToolDefinition]) {
        self.version = version
        self.modules = modules
        self.entityModules = entityModules
        self.tools = tools
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        modules = try container.decode([AIModule].self, forKey: .modules)
        let raw = try container.decode([String: String].self, forKey: .entityModules)
        var mapping: [String: AIModule] = [:]
        for (key, value) in raw {
            guard let module = AIModule(rawValue: value) else {
                throw DecodingError.dataCorruptedError(forKey: .entityModules, in: container, debugDescription: "Unknown module \(value)")
            }
            mapping[key] = module
        }
        entityModules = mapping
        tools = try container.decode([ToolDefinition].self, forKey: .tools)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(modules, forKey: .modules)
        try container.encode(entityModules.mapValues(\.rawValue), forKey: .entityModules)
        try container.encode(tools, forKey: .tools)
    }
}
