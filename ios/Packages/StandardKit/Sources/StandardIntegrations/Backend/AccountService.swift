import Foundation
import Observation

/// Sign-in state for the STANDARD backend (needed only for Claude features; the rest of the
/// app works fully offline without an account).
@MainActor
@Observable
public final class AccountService {
    public enum Status: Equatable, Sendable {
        case notConfigured
        case signedOut
        case signedIn(userID: String)
    }

    public private(set) var status: Status
    public private(set) var lastError: String?
    public private(set) var isWorking = false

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

    /// Called with the identity token from Sign in with Apple.
    public func signIn(identityToken: String) async {
        await perform { try await self.backend.signInWithApple(identityToken: identityToken) }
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
    }

    /// Deletes the server account (conversations, mirror, clients, audit log). Device data stays.
    public func deleteServerAccount() async -> Bool {
        isWorking = true
        defer { isWorking = false }
        do {
            try await backend.deleteAccount()
            status = .signedOut
            lastError = nil
            return true
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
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
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
