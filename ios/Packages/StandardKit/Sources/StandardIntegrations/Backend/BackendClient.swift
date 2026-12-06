import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StandardCore

/// Where the STANDARD backend runs. Read from Info.plist (`StandardBackendURL`, set from
/// `ios/Config/Base.xcconfig`). No URL means every Claude feature is shown as unavailable.
public enum BackendConfiguration {
    public static var baseURL: URL? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "StandardBackendURL") as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("$("), let url = URL(string: trimmed), url.scheme != nil else { return nil }
        return url
    }
}

public enum BackendError: Error, Equatable, LocalizedError {
    case notConfigured
    case notSignedIn
    case http(status: Int, code: String, message: String?)
    case transport(String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .notConfigured: "No STANDARD server is configured for this build."
        case .notSignedIn: "Sign in to use Claude."
        case .http(401, _, _): "Your session has expired. Please sign in again."
        case .http(429, _, _): "Too many requests. Please wait a moment."
        case .http(503, "assistant_unavailable", _): "The assistant is not available on this server."
        case .http(_, _, let message?): message
        case .http(let status, let code, nil): "The server returned an error (\(status) \(code))."
        case .transport(let message): "The server could not be reached: \(message)"
        case .invalidResponse: "The server sent an unexpected response."
        }
    }

    public var isUnauthorized: Bool {
        if case .http(401, _, _) = self { return true }
        return false
    }
}

/// A device session issued by the backend.
public struct DeviceSession: Codable, Hashable, Sendable {
    public var token: String
    public var userId: String
    public var expiresAt: Date

    public var isExpired: Bool { expiresAt <= Date() }
}

/// Secret storage (the Keychain on device).
public protocol SecretStore: AnyObject, Sendable {
    func data(for key: String) -> Data?
    func set(_ data: Data?, for key: String)
}

// MARK: Response bodies

public struct MirrorUploadResult: Codable, Hashable, Sendable {
    public struct Rejected: Codable, Hashable, Sendable {
        public var kind: String
        public var id: String
        public var reason: String
    }
    public var upserted: Int
    public var deleted: Int
    public var rejected: [Rejected]
}

public struct PermissionsUpdateResult: Codable, Hashable, Sendable {
    public var permissions: ClaudePermissions
    public var purgedRecords: Int
    public var rejectedCommands: Int
}

public struct BridgeStatus: Codable, Hashable, Sendable {
    /// Milliseconds since 1970 (server clock).
    public var mirrorSyncedAt: Double?
    public var commandsPulledAt: Double?
    public var mirroredRecords: [String: Int]
    public var openCommands: Int
    public var connectedClients: Int
    /// The server can wake this device with a push (APNs configured on the server).
    public var pushEnabled: Bool?
    /// The server has this account's device token.
    public var pushRegistered: Bool?
}

public struct PairingCode: Codable, Hashable, Sendable {
    public var code: String
    public var expiresAt: Date
}

public struct ConnectedClient: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var clientId: String
    public var clientName: String
    public var scopes: [String]
    public var createdAt: Date
    public var lastUsedAt: Date?
}

public struct ServerAuditEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var at: Date
    public var channel: String
    public var clientName: String?
    public var toolName: String?
    public var module: String?
    public var outcome: String
    public var detail: String?
}

/// HTTP client for the STANDARD backend. The device never holds an Anthropic API key:
/// it only holds its own session token (Keychain) and talks to this server.
public final class BackendClient: @unchecked Sendable {
    private let baseURL: URL?
    private let session: URLSession
    private let secrets: SecretStore
    private let sessionKey = "standard.device-session"
    private let lock = NSLock()

    public init(baseURL: URL? = BackendConfiguration.baseURL, secrets: SecretStore, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.secrets = secrets
        self.session = session
    }

    public var isConfigured: Bool { baseURL != nil }

    /// The remote MCP endpoint the user adds to Claude as a custom connector.
    public var mcpServerURL: URL? { baseURL?.appendingPathComponent("mcp") }

    // MARK: Session

    public var currentSession: DeviceSession? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = secrets.data(for: sessionKey) else { return nil }
        return try? BridgeJSON.decoder().decode(DeviceSession.self, from: data)
    }

    func store(_ session: DeviceSession?) {
        lock.lock()
        defer { lock.unlock() }
        secrets.set(session.flatMap { try? BridgeJSON.encoder().encode($0) }, for: sessionKey)
    }

    public func signInWithApple(identityToken: String) async throws -> DeviceSession {
        let session: DeviceSession = try await send("POST", "/v1/auth/apple", body: ["identityToken": identityToken], authorized: false)
        store(session)
        return session
    }

    /// Development sign-in (`DEV_AUTH=1` on the server). Only compiled into debug builds of the app.
    public func devSignIn(deviceId: String) async throws -> DeviceSession {
        let session: DeviceSession = try await send("POST", "/v1/auth/dev", body: ["deviceId": deviceId], authorized: false)
        store(session)
        return session
    }

    public func signOut() async {
        if currentSession != nil { try? await sendEmpty("POST", "/v1/auth/logout", body: Optional<String>.none) }
        store(nil)
    }

    /// Deletes the account and everything the server stores for it.
    public func deleteAccount() async throws {
        try await sendEmpty("DELETE", "/v1/account", body: Optional<String>.none)
        store(nil)
    }

    // MARK: Assistant

    public func assistantAvailable() async throws -> Bool {
        struct Status: Decodable { var available: Bool }
        let status: Status = try await send("GET", "/v1/assistant/status", body: Optional<String>.none)
        return status.available
    }

    public func createConversation() async throws -> AssistantConversationInfo {
        try await send("POST", "/v1/assistant/conversations", body: Optional<String>.none)
    }

    public func deleteConversation(_ id: String) async throws {
        try await sendEmpty("DELETE", "/v1/assistant/conversations/\(escape(id))", body: Optional<String>.none)
    }

    public func sendTurn(_ request: AssistantTurnRequest, conversationID: String) async throws -> AssistantTurnResponse {
        try await send("POST", "/v1/assistant/conversations/\(escape(conversationID))/turns", body: request)
    }

    // MARK: Bridge

    public func permissions() async throws -> ClaudePermissions {
        try await send("GET", "/v1/bridge/permissions", body: Optional<String>.none)
    }

    public func updatePermissions(_ permissions: ClaudePermissions) async throws -> PermissionsUpdateResult {
        try await send("PUT", "/v1/bridge/permissions", body: permissions)
    }

    public func uploadMirror(_ upload: BridgeUpload) async throws -> MirrorUploadResult {
        try await send("POST", "/v1/bridge/mirror", body: upload)
    }

    public func deleteMirror() async throws {
        try await sendEmpty("DELETE", "/v1/bridge/mirror", body: Optional<String>.none)
    }

    public func openCommands() async throws -> [BridgeCommand] {
        let list: BridgeCommandList = try await send("GET", "/v1/bridge/commands", body: Optional<String>.none)
        return list.commands
    }

    public func acknowledge(_ acks: [BridgeCommandAck]) async throws {
        guard !acks.isEmpty else { return }
        try await sendEmpty("POST", "/v1/bridge/commands/ack", body: BridgeAckBatch(acks: acks))
    }

    public func bridgeStatus() async throws -> BridgeStatus {
        try await send("GET", "/v1/bridge/status", body: Optional<String>.none)
    }

    public func createPairingCode() async throws -> PairingCode {
        try await send("POST", "/v1/bridge/pairing-code", body: Optional<String>.none)
    }

    public func connectedClients() async throws -> [ConnectedClient] {
        struct List: Decodable { var clients: [ConnectedClient] }
        let list: List = try await send("GET", "/v1/bridge/clients", body: Optional<String>.none)
        return list.clients
    }

    public func revokeClient(_ grantID: String) async throws {
        try await sendEmpty("DELETE", "/v1/bridge/clients/\(escape(grantID))", body: Optional<String>.none)
    }

    public func serverAudit(limit: Int = 100) async throws -> [ServerAuditEntry] {
        struct Body: Decodable { var entries: [ServerAuditEntry] }
        let body: Body = try await send("GET", "/v1/bridge/audit?limit=\(limit)", body: Optional<String>.none)
        return body.entries
    }

    /// Registers the APNs token of the device that answers Claude requests.
    public func registerPushToken(_ token: String, environment: String) async throws {
        struct Body: Encodable { var token: String; var environment: String }
        try await sendEmpty("PUT", "/v1/bridge/push-token", body: Body(token: token, environment: environment))
    }

    public func removePushToken() async throws {
        try await sendEmpty("DELETE", "/v1/bridge/push-token", body: Optional<String>.none)
    }

    /// Turns external access off, revokes every client, purges the mirror and rejects open commands.
    public func disconnectExternalClients() async throws {
        try await sendEmpty("POST", "/v1/bridge/disconnect", body: Optional<String>.none)
    }

    // MARK: Transport

    private func escape(_ component: String) -> String {
        component.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? component
    }

    private func makeRequest<Body: Encodable>(_ method: String, _ path: String, body: Body?, authorized: Bool) throws -> URLRequest {
        guard let baseURL else { throw BackendError.notConfigured }
        guard let url = URL(string: path, relativeTo: baseURL) else { throw BackendError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = path.contains("/turns") ? 120 : 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if authorized {
            guard let session = currentSession, !session.isExpired else { throw BackendError.notSignedIn }
            request.setValue("Bearer \(session.token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = try BridgeJSON.encoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func perform(_ request: URLRequest) async throws -> (Data, Int) {
        try await withCheckedThrowingContinuation { continuation in
            let task = session.dataTask(with: request) { data, response, error in
                if let error {
                    continuation.resume(throwing: BackendError.transport(error.localizedDescription))
                    return
                }
                guard let http = response as? HTTPURLResponse else {
                    continuation.resume(throwing: BackendError.invalidResponse)
                    return
                }
                continuation.resume(returning: (data ?? Data(), http.statusCode))
            }
            task.resume()
        }
    }

    private func check(_ data: Data, _ status: Int) throws {
        guard (200..<300).contains(status) else {
            let body = try? BridgeJSON.decoder().decode(BackendErrorBody.self, from: data)
            if status == 401 { store(nil) }
            throw BackendError.http(status: status, code: body?.error ?? "error", message: body?.message)
        }
    }

    private func send<Body: Encodable, Response: Decodable>(_ method: String, _ path: String, body: Body?,
                                                             authorized: Bool = true) async throws -> Response {
        let (data, status) = try await perform(makeRequest(method, path, body: body, authorized: authorized))
        try check(data, status)
        do {
            return try BridgeJSON.decoder().decode(Response.self, from: data)
        } catch {
            throw BackendError.invalidResponse
        }
    }

    private func sendEmpty<Body: Encodable>(_ method: String, _ path: String, body: Body?) async throws {
        let (data, status) = try await perform(makeRequest(method, path, body: body, authorized: true))
        try check(data, status)
    }
}
