import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StandardCore

/// Where the STANDARD backend runs: the address entered in Settings → Account, else the one
/// built into the app (Info.plist `StandardBackendURL`, set from `ios/Config/Base.xcconfig`).
/// No address means every Claude feature asks for a server first.
public enum BackendConfiguration {
    /// UserDefaults key of the address entered in Settings.
    public static let addressDefaultsKey = "standard.server-address"

    public static var builtInURL: URL? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "StandardBackendURL") as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("$("), let url = URL(string: trimmed), url.scheme != nil else { return nil }
        return url
    }

    /// The address entered in Settings; it takes the place of the built-in one.
    public static var customURL: URL? {
        get { UserDefaults.standard.string(forKey: addressDefaultsKey).flatMap(ServerAddress.normalize) }
        set { UserDefaults.standard.set(newValue?.absoluteString, forKey: addressDefaultsKey) }
    }

    public static var baseURL: URL? { customURL ?? builtInURL }
}

public enum BackendError: Error, Equatable, LocalizedError {
    case notConfigured
    case notSignedIn
    case http(status: Int, code: String, message: String?)
    case transport(String)
    case invalidResponse
    /// The session's App Attest key is gone (for example after restoring to a new iPhone).

    public var errorDescription: String? {
        switch self {
        case .notConfigured: "Connect a Life OS server first (Settings → Account)."
        case .notSignedIn: "Sign in to use Claude."
        case .http(401, "invalid_account_key", let message): message ?? "That account key is not valid for this server."
        case .http(401, _, _): "Your session has expired. Please sign in again."
        case .http(429, "server_full", let message): message ?? "This server takes no new accounts today. Try again tomorrow."
        case .http(429, _, _): "Too many requests. Please wait a moment."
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

/// How a device session was started.
public enum SignInMethod: String, Codable, Hashable, Sendable {
    case apple
    /// Signed in with an account key, or the account was made on this device (a personal
    /// server set up here, or a new account on a shared server).
    case accountKey
    case development
}

/// A device session issued by the backend.
public struct DeviceSession: Codable, Hashable, Sendable {
    public var token: String
    public var userId: String
    public var expiresAt: Date
    /// App Attest key the server bound to this session at sign-in.
    public var attestKeyID: String?
    /// nil for sessions stored before STANDARD recorded it.
    public var method: SignInMethod?

    public var isExpired: Bool { expiresAt <= Date() }
}

/// How a server lets the app sign in (`GET /v1/auth/options`).
public struct ServerOptions: Codable, Hashable, Sendable {
    public struct Owner: Codable, Hashable, Sendable {
        /// Someone has set up the server; signing in then needs the owner's account key.
        public var claimed: Bool
        /// Shared server: anyone with the app can create an account here. Nil from older servers.
        public var open: Bool?

        public var isOpen: Bool { open == true }
    }
    /// Sign in with Apple is configured (needs an App Store or TestFlight build of the app).
    public var apple: Bool
    /// Personal server sign-in; nil when the server does not offer it.
    public var owner: Owner?
    /// Development sign-in (local servers only).
    public var dev: Bool
    public var appAttest: String
}

/// The result of setting up a personal server, or of a new account on a shared one: the session
/// and the account key, shown once.
public struct OwnerClaim: Sendable {
    public var session: DeviceSession
    public var accountKey: String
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
    private var configuredURL: URL?
    private let session: URLSession
    private let secrets: SecretStore
    private let sessionKey = "standard.device-session"
    private let lock = NSLock()
    private let attester: AppAttesting?

    public init(baseURL: URL? = BackendConfiguration.baseURL, secrets: SecretStore, session: URLSession = .shared,
                attester: AppAttesting? = nil) {
        configuredURL = baseURL
        self.secrets = secrets
        self.session = session
        self.attester = attester
    }

    /// The server this client talks to.
    public var baseURL: URL? {
        lock.lock()
        defer { lock.unlock() }
        return configuredURL
    }

    public var isConfigured: Bool { baseURL != nil }

    /// Talks to another server from now on. The session of the previous one is forgotten on
    /// this device (sign out first to end it on that server).
    public func useServer(_ url: URL?) {
        lock.lock()
        defer { lock.unlock() }
        configuredURL = url
        secrets.set(nil, for: sessionKey)
    }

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

    private struct SignInResponse: Decodable {
        var token: String
        var userId: String
        var expiresAt: Date
        var attested: Bool?
        var accountKey: String?
    }

    /// What a server offers for signing in: the configured one, or `url` (which also checks
    /// that a STANDARD server answers there before the app switches to it).
    public func serverOptions(at url: URL? = nil) async throws -> ServerOptions {
        try await send("GET", "/v1/auth/options", body: Optional<String>.none, authorized: false, base: url)
    }

    // MARK: Personal server (account key)

    /// Sets up a personal server: this account becomes its owner. The account key is returned
    /// once and kept in this device's Keychain.
    public func claimServer() async throws -> OwnerClaim {
        try await newAccount(path: "/v1/auth/claim")
    }

    /// Shared server: creates an account for this device. Its account key is returned once and
    /// kept in this device's Keychain.
    public func signUp() async throws -> OwnerClaim {
        try await newAccount(path: "/v1/auth/sign-up")
    }

    private func newAccount(path: String) async throws -> OwnerClaim {
        let response: SignInResponse = try await send("POST", path, body: Optional<String>.none, authorized: false)
        guard let accountKey = response.accountKey else { throw BackendError.invalidResponse }
        let session = DeviceSession(token: response.token, userId: response.userId, expiresAt: response.expiresAt,
                                    attestKeyID: nil, method: .accountKey)
        store(session)
        saveAccountKey(accountKey)
        return OwnerClaim(session: session, accountKey: accountKey)
    }

    /// Signs the owner of a personal server in on this device.
    public func signIn(accountKey: String) async throws -> DeviceSession {
        let key = AccountKey.formatted(accountKey)
        let response: SignInResponse = try await send("POST", "/v1/auth/account-key", body: ["accountKey": key], authorized: false)
        let session = DeviceSession(token: response.token, userId: response.userId, expiresAt: response.expiresAt,
                                    attestKeyID: nil, method: .accountKey)
        store(session)
        saveAccountKey(key)
        return session
    }

    /// Replaces the account key; the old one stops working. Signed-in devices stay signed in.
    public func renewAccountKey() async throws -> String {
        struct Body: Decodable { var accountKey: String }
        let body: Body = try await send("POST", "/v1/account/key", body: Optional<String>.none)
        saveAccountKey(body.accountKey)
        return body.accountKey
    }

    /// The account key for the current server, if this device has it (Keychain, this device only).
    public var savedAccountKey: String? {
        guard let name = accountKeyName(for: baseURL), let data = secrets.data(for: name) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func saveAccountKey(_ key: String?) {
        guard let name = accountKeyName(for: baseURL) else { return }
        secrets.set(key.map { Data($0.utf8) }, for: name)
    }

    /// One key per server, so switching servers and back keeps both.
    private func accountKeyName(for url: URL?) -> String? {
        guard let url, let host = url.host else { return nil }
        return "standard.account-key.\(host)\(url.port.map { ":\($0)" } ?? "")"
    }

    /// Signs in with an Apple identity token. Where the device and server support App Attest,
    /// a fresh device key is attested over a one-time server challenge and bound to the session.
    public func signInWithApple(identityToken: String) async throws -> DeviceSession {
        struct Body: Encodable {
            var identityToken: String
            var attestation: AttestationBody?
        }
        let attestation = await makeAttestation()
        let response: SignInResponse = try await send("POST", "/v1/auth/apple",
                                                      body: Body(identityToken: identityToken, attestation: attestation),
                                                      authorized: false)
        let session = DeviceSession(token: response.token, userId: response.userId, expiresAt: response.expiresAt,
                                    attestKeyID: response.attested == true ? attestation?.keyId : nil, method: .apple)
        store(session)
        return session
    }

    /// Development sign-in (`DEV_AUTH=1` on the server). Only compiled into debug builds of the app.
    public func devSignIn(deviceId: String) async throws -> DeviceSession {
        let response: SignInResponse = try await send("POST", "/v1/auth/dev", body: ["deviceId": deviceId], authorized: false)
        let session = DeviceSession(token: response.token, userId: response.userId, expiresAt: response.expiresAt,
                                    attestKeyID: nil, method: .development)
        store(session)
        return session
    }

    /// nil when the device cannot attest or the server does not use App Attest (404); the
    /// server then decides whether to accept the sign-in.
    private func makeAttestation() async -> AttestationBody? {
        guard let attester, attester.isSupported else { return nil }
        struct Challenge: Decodable { var challenge: String }
        guard let challenge: Challenge = try? await send("POST", "/v1/auth/attest-challenge", body: Optional<String>.none, authorized: false),
              let challengeData = Base64URL.decode(challenge.challenge) else { return nil }
        do {
            // A new key per sign-in: keys are never shared between accounts.
            let keyID = try await attester.generateKey()
            let object = try await attester.attestKey(keyID, challenge: challengeData)
            return AttestationBody(keyId: keyID, attestationObject: object.base64EncodedString(), challenge: challenge.challenge)
        } catch {
            return nil
        }
    }

    public func signOut() async {
        if currentSession != nil { try? await sendEmpty("POST", "/v1/auth/logout", body: Optional<String>.none) }
        store(nil)
    }

    /// Deletes the account and everything the server stores for it (a personal server is free
    /// to be set up again, so its account key is removed from this device too).
    public func deleteAccount() async throws {
        try await sendEmpty("DELETE", "/v1/account", body: Optional<String>.none)
        store(nil)
        saveAccountKey(nil)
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

    public func connectRequest(_ id: String) async throws -> ConnectRequest {
        try await send("GET", "/v1/bridge/connect-requests/\(escape(id))", body: Optional<String>.none)
    }

    public func answerConnectRequest(_ id: String, allow: Bool, scopes: [String]) async throws {
        struct Answer: Encodable { var allow: Bool; var scopes: [String] }
        try await sendEmpty("POST", "/v1/bridge/connect-requests/\(escape(id))",
                            body: Answer(allow: allow, scopes: allow ? scopes : []))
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

    private func makeRequest<Body: Encodable>(_ method: String, _ path: String, body: Body?, authorized: Bool,
                                              base: URL? = nil) throws -> URLRequest {
        guard let baseURL = base ?? baseURL else { throw BackendError.notConfigured }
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
                                                             authorized: Bool = true, base: URL? = nil) async throws -> Response {
        let data = try await exchange(method, path, body: body, authorized: authorized, base: base)
        do {
            return try BridgeJSON.decoder().decode(Response.self, from: data)
        } catch {
            throw BackendError.invalidResponse
        }
    }

    private func sendEmpty<Body: Encodable>(_ method: String, _ path: String, body: Body?) async throws {
        _ = try await exchange(method, path, body: body, authorized: true)
    }

    private func exchange<Body: Encodable>(_ method: String, _ path: String, body: Body?, authorized: Bool,
                                           base: URL? = nil) async throws -> Data {
        let request = try makeRequest(method, path, body: body, authorized: authorized, base: base)
        let (data, status) = try await perform(request)
        try check(data, status)
        return data
    }
}
