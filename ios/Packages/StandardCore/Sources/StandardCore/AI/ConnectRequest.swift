import Foundation

/// Public details of a pending connection. The browser keeps its own, separate request ID.
public struct ConnectRequest: Codable, Hashable, Sendable, Identifiable {
    public struct Module: Codable, Hashable, Sendable, Identifiable {
        public var module: String
        public var title: String
        public var sensitive: Bool
        public var read: Bool
        public var write: Bool
        public var id: String { module }

        /// A write grant includes read access. Do not invent a read-only scope for a write-only request.
        public func choices(in permissions: ClaudePermissions) -> [ModuleAccessLevel] {
            guard let known = AIModule(rawValue: module), permissions.externalAccessEnabled else { return [.off] }
            let limit = permissions.level(for: known)
            var choices: [ModuleAccessLevel] = [.off]
            if read && limit >= .readOnly { choices.append(.readOnly) }
            if write && limit == .readWrite { choices.append(.readWrite) }
            return choices
        }
    }

    public var id: String
    public var clientName: String
    public var returnHost: String
    public var isClaude: Bool
    public var expiresAt: Date
    public var modules: [Module]

    /// What the review starts with, as on the approval page: each module at the most the app
    /// asked for and Settings → Claude allows. Health, Journal and Mail stay off until chosen.
    public func initialSelection(in permissions: ClaudePermissions) -> [String: ModuleAccessLevel] {
        var selection: [String: ModuleAccessLevel] = [:]
        for item in modules where !item.sensitive && AIModule(rawValue: item.module)?.isSensitive != true {
            if let best = item.choices(in: permissions).last, best != .off { selection[item.id] = best }
        }
        return selection
    }

    public func scopes(for selection: [String: ModuleAccessLevel], in permissions: ClaudePermissions) -> [String] {
        modules.compactMap { item in
            guard let level = selection[item.id], level != .off,
                  item.choices(in: permissions).contains(level) else { return nil }
            return item.module + (level == .readWrite ? ":write" : ":read")
        }
    }
}
