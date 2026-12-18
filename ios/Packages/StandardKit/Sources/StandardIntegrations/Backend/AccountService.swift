import Foundation
import Observation
import StandardCore

/// The STANDARD server and the sign-in to it (needed only for Claude features; the rest of the
/// app works fully offline without an account).
@MainActor
@Observable
public final class AccountService {
    public enum Status: Equatable, Sendable {
        /// No server address yet.
        case notConfigured
        case signedOut
        case signedIn(userID: String)
    }

    public private(set) var status: Status
    public private(set) var lastError: String?
    public private(set) var isWorking = false
    /// How the current server lets the app sign in; nil until loaded.
    public private(set) var options: ServerOptions?
    public private(set) var optionsError: String?
    /// The account key created when this device set up the server. Shown once, then cleared.
    public var newAccountKey: String?

    /// Another account or server: the Claude mirror starts over. `serverChanged` is true when
    /// the server itself changed (sharing with Claude apps is then turned off until the user
    /// allows it for the new server).
    @ObservationIgnored public var onAccountChange: ((_ serverChanged: Bool) -> Void)?
    @ObservationIgnored private let backend: BackendClient

    public init(backend: BackendClient) {
        self.backend = backend
        if !backend.isConfigured {
            status = .notConfigured
        } else if let session = backend.currentSession, !session.isExpired {
            status = .signedIn(userID: session.userId)
        } else {
            status = .signedOut
        }
    }

    public var isSignedIn: Bool {
        if case .signedIn = status { return true }
        return false
    }

    public var serverURL: URL? { backend.baseURL }
    public var signInMethod: SignInMethod? { backend.currentSession?.method }
    public var usesCustomServer: Bool { BackendConfiguration.customURL != nil }
    public var hasBuiltInServer: Bool { BackendConfiguration.builtInURL != nil }
    /// The owner's account key for this server, if this device has it.
    public var savedAccountKey: String? { backend.savedAccountKey }

    // MARK: Server

    /// Loads how the server lets the app sign in.
    public func loadOptions() async {
        guard backend.isConfigured else {
            options = nil
            return
        }
        do {
            options = try await backend.serverOptions()
            optionsError = nil
        } catch {
            optionsError = message(for: error)
        }
    }

    /// Switches to the server at `address` once a STANDARD server answers there. This device
    /// signs out of the previous server first. Returns a message when it did not switch.
    public func connect(to address: String) async -> String? {
        guard let url = ServerAddress.normalize(address) else {
            return "Enter the server's https address, for example https://your-server.vercel.app."
        }
        isWorking = true
        defer { isWorking = false }
        let found: ServerOptions
        do {
            found = try await backend.serverOptions(at: url)
        } catch {
            return "No Life OS server answered at \(url.host ?? address). Check the address and try again. (\(message(for: error)))"
        }
        guard url != backend.baseURL else {
            options = found
            return nil
        }
        if backend.currentSession != nil { await backend.signOut() }
        BackendConfiguration.customURL = url
        backend.useServer(url)
        options = found
        optionsError = nil
        lastError = nil
        status = .signedOut
        onAccountChange?(true)
        return nil
    }

    /// Goes back to the server built into this app, if there is one.
    public func useBuiltInServer() async {
        if backend.currentSession != nil { await backend.signOut() }
        BackendConfiguration.customURL = nil
        backend.useServer(BackendConfiguration.builtInURL)
        options = nil
        optionsError = nil
        lastError = nil
        refresh()
        onAccountChange?(true)
    }

    // MARK: Sign-in

    /// Called with the identity token from Sign in with Apple.
    public func signIn(identityToken: String) async {
        await perform { try await self.backend.signInWithApple(identityToken: identityToken) }
    }

    /// Personal server without an owner: this device sets it up and receives the account key.
    public func setUpServer() async {
        await perform {
            let claim = try await self.backend.claimServer()
            self.newAccountKey = claim.accountKey
            return claim.session
        }
        await loadOptions()
    }

    /// Shared server: creates an account for this device; its account key is shown once.
    public func createAccount() async {
        await perform {
            let account = try await self.backend.signUp()
            self.newAccountKey = account.accountKey
            return account.session
        }
        await loadOptions()
    }

    /// Personal or shared server: signs in with an account key.
    public func signIn(accountKey: String) async {
        guard let key = AccountKey.normalize(accountKey) else {
            lastError = "An account key has 25 letters and digits in groups of five, like K7M2Q-9X4TP-…"
            return
        }
        await perform { try await self.backend.signIn(accountKey: key) }
    }

    /// Replaces the account key (the old one stops working). Returns the new key.
    public func renewAccountKey() async -> String? {
        isWorking = true
        defer { isWorking = false }
        do {
            let key = try await backend.renewAccountKey()
            lastError = nil
            return key
        } catch {
            lastError = message(for: error)
            if (error as? BackendError)?.isUnauthorized == true { refresh() }
            return nil
        }
    }

    #if DEBUG
    /// Debug builds only: signs in with a per-install id against a server running with DEV_AUTH=1.
    public func devSignIn(installationID: String) async {
        await perform { try await self.backend.devSignIn(deviceId: installationID) }
    }
    #endif

    public func signOut() async {
        await backend.signOut()
        status = backend.isConfigured ? .signedOut : .notConfigured
        onAccountChange?(false)
    }

    /// Deletes the server account (data shared with Claude, connected clients, audit log). Device data stays.
    public func deleteServerAccount() async -> Bool {
        isWorking = true
        defer { isWorking = false }
        do {
            try await backend.deleteAccount()
            status = .signedOut
            lastError = nil
            onAccountChange?(false)
            await loadOptions()
            return true
        } catch {
            lastError = message(for: error)
            return false
        }
    }

    /// Re-reads the stored session (e.g. after the server answered 401).
    public func refresh() {
        guard backend.isConfigured else { status = .notConfigured; return }
        if let session = backend.currentSession, !session.isExpired {
            status = .signedIn(userID: session.userId)
        } else {
            status = .signedOut
        }
    }

    private func perform(_ action: @escaping () async throws -> DeviceSession) async {
        isWorking = true
        defer { isWorking = false }
        do {
            let session = try await action()
            status = .signedIn(userID: session.userId)
            lastError = nil
            onAccountChange?(false)
        } catch {
            lastError = message(for: error)
        }
    }

    private func message(for error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
