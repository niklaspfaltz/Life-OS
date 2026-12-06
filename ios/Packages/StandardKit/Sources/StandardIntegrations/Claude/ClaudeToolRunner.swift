import Foundation
import StandardCore
import StandardData

/// A change Claude proposed that waits for the user's decision.
public struct ProposedChange: Identifiable, Sendable {
    /// Tool-use id (in-app) or command id (external).
    public var id: String
    public var toolName: String
    public var write: ToolWrite
    public var summary: String
    public var reason: String
    public var module: AIModule?
    public var access: AIAccess
    public var source: AIActionLog.Source
    public var clientName: String
    public var assignedID: String?
}

/// Decides and runs one Claude tool call on the device: authorisation (`ToolAuthorizer`),
/// reads (`BridgeReader` over the same records the mirror uses), writes (`ToolWriteApplier`),
/// deletion requests and the audit log. Used by the in-app assistant and the bridge.
@MainActor
public final class ClaudeToolRunner {
    public enum Resolution: Sendable {
        case result(JSONValue, isError: Bool)
        case needsApproval(ProposedChange)
    }

    private let store: DataStore
    private let preferences: PreferencesStore
    private let applier: ToolWriteApplier
    private let authorizer: ToolAuthorizer
    public var calendar: Calendar

    public init(store: DataStore, preferences: PreferencesStore, applier: ToolWriteApplier, catalog: ToolCatalog,
                calendar: Calendar = .current) {
        self.store = store
        self.preferences = preferences
        self.applier = applier
        self.authorizer = ToolAuthorizer(catalog: catalog)
        self.calendar = calendar
    }

    public var catalog: ToolCatalog { authorizer.catalog }

    /// - Parameter records: loads the records reads run against (only called for reads).
    public func handle(toolUseID: String, toolName: String, arguments: [String: JSONValue], channel: ToolChannel,
                       clientName: String, assignedID: String? = nil, remoteCommandID: String? = nil,
                       forceConfirmation: Bool = false, now: Date = Date(),
                       records: () async -> [BridgeRecord]) async -> Resolution {
        let source: AIActionLog.Source = channel == .inApp ? .inApp : .external
        let tool = catalog.tool(named: toolName)
        let module = tool.flatMap { catalog.module(for: $0, arguments: arguments) }
        let access = tool?.access
        var decision = authorizer.authorize(toolName: toolName, arguments: arguments, permissions: preferences.claudePermissions,
                                            channel: channel,
                                            targetIsExternalCalendarEvent: applier.targetsExternalCalendarEvent(toolName: toolName, arguments: arguments))
        // The server may ask for the user's approval where the device alone would not
        // (e.g. a stricter server policy); the stricter of the two wins.
        if forceConfirmation, case .execute = decision, access != .read, access != .delete {
            decision = .requireConfirmation(reason: "Waiting for your approval.")
        }
        switch decision {
        case .denied(let reason):
            store.claude.log(source: source, toolName: toolName, module: module, access: access, status: .denied,
                             summary: reason, clientName: clientName)
            return .result(["error": .string(reason)], isError: true)

        case .execute where access == .read:
            do {
                let reader = BridgeReader(calendar: calendar, now: now, records: await records())
                let value = try reader.run(toolName, arguments: arguments)
                store.claude.log(source: source, toolName: toolName, module: module, access: .read, status: .read,
                                 summary: "Read \(module?.title ?? "data")", clientName: clientName)
                return .result(value, isError: false)
            } catch {
                return .result(["error": .string(Self.message(for: error))], isError: true)
            }

        case .execute, .pendingDeletion:
            let write: ToolWrite
            do {
                write = try ToolWriteParser.parse(toolName: toolName, arguments: arguments, calendar: calendar)
            } catch {
                return .result(["error": .string(Self.message(for: error))], isError: true)
            }
            return .result(apply(write, toolName: toolName, module: module, access: access ?? .update, source: source,
                                 clientName: clientName, assignedID: assignedID, remoteCommandID: remoteCommandID), isError: false)
                .markingErrors()

        case .requireConfirmation(let reason):
            do {
                let write = try ToolWriteParser.parse(toolName: toolName, arguments: arguments, calendar: calendar)
                let change = ProposedChange(id: toolUseID, toolName: toolName, write: write, summary: write.summary(calendar: calendar),
                                            reason: reason, module: module, access: access ?? .update, source: source,
                                            clientName: clientName, assignedID: assignedID)
                store.claude.log(source: source, toolName: toolName, module: module, access: access, status: .proposed,
                                 summary: change.summary, clientName: clientName)
                return .needsApproval(change)
            } catch {
                return .result(["error": .string(Self.message(for: error))], isError: true)
            }
        }
    }

    /// The user approved a proposed change. Permissions are checked again: they may have
    /// changed while the proposal was waiting.
    public func applyApproved(_ change: ProposedChange, channel: ToolChannel) -> (JSONValue, isError: Bool) {
        let module = change.module
        if let module, !preferences.claudePermissions.level(for: module).allows(change.access) {
            let reason = "Claude no longer has access to \(module.title)."
            store.claude.log(source: change.source, toolName: change.toolName, module: module, access: change.access,
                             status: .denied, summary: reason, clientName: change.clientName)
            return (["error": .string(reason)], true)
        }
        if channel == .external && !preferences.claudePermissions.externalAccessEnabled {
            return (["error": "External Claude access is turned off in STANDARD."], true)
        }
        let value = apply(change.write, toolName: change.toolName, module: module, access: change.access, source: change.source,
                          clientName: change.clientName, assignedID: change.assignedID, remoteCommandID: nil, approved: true)
        return (value, value.objectValue?["error"] != nil)
    }

    public static func message(for error: Error) -> String {
        if let error = error as? BridgeReader.ReadError { return error.message }
        if let error = error as? ToolWriteError { return error.message }
        return error.localizedDescription
    }

    public func reject(_ change: ProposedChange) -> JSONValue {
        store.claude.log(source: change.source, toolName: change.toolName, module: change.module, access: change.access,
                         status: .rejected, summary: "Declined: \(change.summary)", clientName: change.clientName)
        return ["status": "rejected", "message": "The user declined this change. Do not retry it unless they ask."]
    }

    private func apply(_ write: ToolWrite, toolName: String, module: AIModule?, access: AIAccess, source: AIActionLog.Source,
                       clientName: String, assignedID: String?, remoteCommandID: String?, approved: Bool = false) -> JSONValue {
        do {
            let outcome = try applier.apply(write, assignedID: assignedID, source: source, clientName: clientName,
                                            remoteCommandID: remoteCommandID)
            if case .requestDeletion = write {
                // ClaudeActivityRepository already logged the request.
            } else {
                store.claude.log(source: source, toolName: toolName, module: module, access: access,
                                 status: approved ? .approved : .executed, summary: outcome.summary, entityRef: outcome.entityRef,
                                 clientName: clientName)
            }
            return outcome.result
        } catch {
            let message = (error as? ToolWriteError)?.message ?? error.localizedDescription
            store.claude.log(source: source, toolName: toolName, module: module, access: access, status: .failed,
                             summary: message, clientName: clientName)
            return ["error": .string(message)]
        }
    }
}

private extension ClaudeToolRunner.Resolution {
    /// Write outcomes carry `{"error": …}` on failure; surface that as a tool error.
    func markingErrors() -> ClaudeToolRunner.Resolution {
        if case .result(let value, _) = self, value.objectValue?["error"] != nil { return .result(value, isError: true) }
        return self
    }
}
