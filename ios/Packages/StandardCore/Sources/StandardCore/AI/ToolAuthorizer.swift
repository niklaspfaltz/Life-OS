import Foundation

/// Where a tool call comes from.
public enum ToolChannel: String, Codable, Sendable {
    /// The in-app assistant (the user is looking at the conversation).
    case inApp
    /// An external MCP client (Claude Desktop, claude.ai) via the backend bridge.
    case external
}

public enum ToolDecision: Equatable, Sendable {
    /// Run it now (reads; external creates/updates for authorised modules).
    case execute
    /// Show the change to the user; apply only after approval.
    case requireConfirmation(reason: String)
    /// Never delete directly: create a `PendingDeletion` for the user to approve.
    case pendingDeletion
    case denied(reason: String)

    public var isAllowed: Bool {
        if case .denied = self { return false }
        return true
    }
}

/// The single policy that decides what Claude may do. Used on device for in-app tool calls
/// and for commands arriving from the MCP bridge; mirrored by the backend.
public struct ToolAuthorizer: Sendable {
    public let catalog: ToolCatalog

    /// Tools that always require the user's confirmation even when writes are allowed,
    /// because they restructure a day or touch external (Apple) calendars.
    public static let alwaysConfirm: Set<String> = ["create_daily_plan", "update_daily_plan"]

    public init(catalog: ToolCatalog) {
        self.catalog = catalog
    }

    public func authorize(toolName: String, arguments: [String: JSONValue], permissions: ClaudePermissions,
                          channel: ToolChannel, targetIsExternalCalendarEvent: Bool = false) -> ToolDecision {
        guard let tool = catalog.tool(named: toolName) else {
            return .denied(reason: "Unknown tool \(toolName).")
        }
        guard let module = catalog.module(for: tool, arguments: arguments) else {
            return .denied(reason: "The item type is not recognised.")
        }
        if channel == .external && !permissions.externalAccessEnabled {
            return .denied(reason: "External Claude access is turned off in STANDARD.")
        }
        if module == .health && !permissions.healthDataAuthorized {
            return .denied(reason: "Health data has not been authorised for Claude.")
        }
        let level = permissions.level(for: module)
        guard level.allows(tool.access) else {
            switch level {
            case .off: return .denied(reason: "Claude has no access to \(module.title).")
            default: return .denied(reason: "Claude may only read \(module.title).")
            }
        }

        if case .failure(let error) = ToolArgumentValidator.validate(arguments: .object(arguments), schema: tool.inputSchema) {
            return .denied(reason: "Invalid input: \(error.message)")
        }

        switch tool.access {
        case .read:
            return .execute
        case .delete:
            return .pendingDeletion
        case .create, .update:
            if Self.alwaysConfirm.contains(tool.name) {
                return .requireConfirmation(reason: "Plans are applied only after you review them.")
            }
            let wantsAppleCalendar = tool.name == "create_calendar_event" && arguments["destination"]?.stringValue == "apple"
            if wantsAppleCalendar || (tool.name == "update_calendar_event" && targetIsExternalCalendarEvent) {
                return .requireConfirmation(reason: "Changes to Apple Calendar need your confirmation.")
            }
            switch channel {
            case .external:
                return .execute
            case .inApp:
                return permissions.autoApplyInAppChanges ? .execute : .requireConfirmation(reason: "Review this change before it is applied.")
            }
        }
    }
}
