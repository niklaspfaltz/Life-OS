import Foundation

public enum ToolDecision: Equatable, Sendable {
    /// Run it now (reads; creates/updates for authorised modules).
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

/// The single policy that decides what the user's connected Claude may do. The backend runs
/// its port (`backend/src/lib/authorizer.ts`) for MCP calls; the device runs this one again
/// on every command from the bridge before it applies anything.
public struct ToolAuthorizer: Sendable {
    public let catalog: ToolCatalog

    /// Tools that always require the user's confirmation even when writes are allowed,
    /// because they restructure a day or change how the app itself works.
    public static let alwaysConfirm: Set<String> = [
        "create_daily_plan", "update_daily_plan", "create_custom_module", "update_custom_module", "update_app_layout",
    ]

    /// Why a tool in `alwaysConfirm` waits for the user.
    public static func confirmationReason(for toolName: String) -> String {
        if toolName.hasSuffix("_custom_module") { return "Module changes are applied only after you review them." }
        if toolName == "update_app_layout" { return "Changes to the look and layout are applied only after you review them." }
        return "Plans are applied only after you review them."
    }

    public init(catalog: ToolCatalog) {
        self.catalog = catalog
    }

    public func authorize(toolName: String, arguments: [String: JSONValue], permissions: ClaudePermissions,
                          targetIsExternalCalendarEvent: Bool = false) -> ToolDecision {
        guard let tool = catalog.tool(named: toolName) else {
            return .denied(reason: "Unknown tool \(toolName).")
        }
        guard let module = catalog.module(for: tool, arguments: arguments) else {
            return .denied(reason: "The item type is not recognised.")
        }
        if !permissions.externalAccessEnabled {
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
                return .requireConfirmation(reason: Self.confirmationReason(for: tool.name))
            }
            let wantsAppleCalendar = tool.name == "create_calendar_event" && arguments["destination"]?.stringValue == "apple"
            if wantsAppleCalendar || (tool.name == "update_calendar_event" && targetIsExternalCalendarEvent) {
                return .requireConfirmation(reason: "Changes to Apple Calendar need your confirmation.")
            }
            return .execute
        }
    }
}
