import Foundation

/// Modules Claude can be granted access to. Matches `modules` in `shared/tool-catalog.json`.
public enum AIModule: String, Codable, CaseIterable, Sendable, Identifiable {
    case calendar, tasks, habits, health, journal, collector, knowledge, goals, planner, focus, insights

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .calendar: "Calendar"
        case .tasks: "Tasks"
        case .habits: "Habits"
        case .health: "Health"
        case .journal: "Journal"
        case .collector: "Collector"
        case .knowledge: "Knowledge"
        case .goals: "Goals"
        case .planner: "Planner"
        case .focus: "Focus"
        case .insights: "Insights"
        }
    }

    /// Highly sensitive modules are off by default and shown with an extra explanation.
    public var isSensitive: Bool { self == .health || self == .journal }
}

public enum AIAccess: String, Codable, CaseIterable, Sendable {
    case read, create, update, delete

    public var isWrite: Bool { self != .read }
}

/// Per-module access level.
public enum ModuleAccessLevel: String, Codable, CaseIterable, Sendable, Comparable {
    case off, readOnly, readWrite

    private var rank: Int {
        switch self {
        case .off: 0
        case .readOnly: 1
        case .readWrite: 2
        }
    }

    public static func < (lhs: ModuleAccessLevel, rhs: ModuleAccessLevel) -> Bool { lhs.rank < rhs.rank }

    public func allows(_ access: AIAccess) -> Bool {
        switch access {
        case .read: self >= .readOnly
        case .create, .update, .delete: self == .readWrite
        }
    }
}

/// The user's Claude authorisation settings. Synced to the backend so it can enforce them.
public struct ClaudePermissions: Codable, Hashable, Sendable {
    public var modules: [AIModule: ModuleAccessLevel]
    /// Extra, explicit consent required before any health data is shared with Claude.
    public var healthDataAuthorized: Bool
    /// External Claude clients (MCP) may connect. Off until the user pairs a client.
    public var externalAccessEnabled: Bool
    /// In-app: apply create/update tool calls without a confirmation step.
    /// Off by default — the user reviews every change.
    public var autoApplyInAppChanges: Bool

    public init(modules: [AIModule: ModuleAccessLevel], healthDataAuthorized: Bool = false,
                externalAccessEnabled: Bool = false, autoApplyInAppChanges: Bool = false) {
        self.modules = modules
        self.healthDataAuthorized = healthDataAuthorized
        self.externalAccessEnabled = externalAccessEnabled
        self.autoApplyInAppChanges = autoApplyInAppChanges
    }

    /// Default from the specification: read/create/update for authorised modules; journal and
    /// health are not authorised until the user enables them explicitly.
    public static let `default`: ClaudePermissions = {
        var modules: [AIModule: ModuleAccessLevel] = [:]
        for module in AIModule.allCases { modules[module] = module.isSensitive ? .off : .readWrite }
        return ClaudePermissions(modules: modules)
    }()

    /// Everything off (used after "Disconnect Claude").
    public static let none: ClaudePermissions = {
        var modules: [AIModule: ModuleAccessLevel] = [:]
        for module in AIModule.allCases { modules[module] = .off }
        return ClaudePermissions(modules: modules)
    }()

    public func level(for module: AIModule) -> ModuleAccessLevel {
        let level = modules[module] ?? .off
        if module == .health && !healthDataAuthorized { return .off }
        return level
    }

    public mutating func setLevel(_ level: ModuleAccessLevel, for module: AIModule) {
        modules[module] = level
    }

    public var enabledModules: [AIModule] {
        AIModule.allCases.filter { level(for: $0) != .off }
    }

    // Stable JSON with string keys (rather than Swift's default array encoding for enum keys).
    private enum CodingKeys: String, CodingKey {
        case modules, healthDataAuthorized, externalAccessEnabled, autoApplyInAppChanges
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decodeIfPresent([String: String].self, forKey: .modules) ?? [:]
        var modules: [AIModule: ModuleAccessLevel] = [:]
        for module in AIModule.allCases {
            modules[module] = raw[module.rawValue].flatMap(ModuleAccessLevel.init(rawValue:)) ?? .off
        }
        self.modules = modules
        healthDataAuthorized = try container.decodeIfPresent(Bool.self, forKey: .healthDataAuthorized) ?? false
        externalAccessEnabled = try container.decodeIfPresent(Bool.self, forKey: .externalAccessEnabled) ?? false
        autoApplyInAppChanges = try container.decodeIfPresent(Bool.self, forKey: .autoApplyInAppChanges) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        var raw: [String: String] = [:]
        for module in AIModule.allCases { raw[module.rawValue] = (modules[module] ?? .off).rawValue }
        try container.encode(raw, forKey: .modules)
        try container.encode(healthDataAuthorized, forKey: .healthDataAuthorized)
        try container.encode(externalAccessEnabled, forKey: .externalAccessEnabled)
        try container.encode(autoApplyInAppChanges, forKey: .autoApplyInAppChanges)
    }
}
