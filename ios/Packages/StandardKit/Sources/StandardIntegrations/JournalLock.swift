import Foundation
import Observation
import StandardData

/// Keeps the journal behind Face ID / Touch ID / the device passcode when the user turns the
/// lock on (Settings → Journal). The journal locks whenever the app goes to the background.
/// The lock hides the journal in STANDARD's UI and guards the data export; what Claude may
/// read is decided separately by the Journal permission in Settings → Claude.
@MainActor
@Observable
public final class JournalLock {
    public private(set) var isUnlocked = false
    public private(set) var isAuthenticating = false
    /// Message from the last failed attempt.
    public private(set) var lastError: String?

    @ObservationIgnored private let authenticator: DeviceAuthenticating
    @ObservationIgnored private let preferences: PreferencesStore

    public init(authenticator: DeviceAuthenticating, preferences: PreferencesStore) {
        self.authenticator = authenticator
        self.preferences = preferences
    }

    public var isEnabled: Bool { preferences.journalLockEnabled }
    /// Whether journal content may be shown now.
    public var isOpen: Bool { !isEnabled || isUnlocked }
    public func availability() -> DeviceAuthAvailability { authenticator.availability() }

    /// Asks for Face ID / passcode. Returns whether the journal is open afterwards.
    @discardableResult
    public func unlock(reason: String = "Unlock your journal") async -> Bool {
        if isOpen { return true }
        guard await confirmOwner(reason: reason) else { return false }
        isUnlocked = true
        return true
    }

    public func lock() {
        isUnlocked = false
    }

    /// Turning the lock on or off both need the owner's confirmation, so nobody holding an
    /// unlocked phone can remove it (or set it up as someone else's).
    @discardableResult
    public func setEnabled(_ enabled: Bool) async -> Bool {
        guard enabled != isEnabled else { return true }
        if enabled, case .unavailable(let reason) = authenticator.availability() {
            lastError = reason
            return false
        }
        let reason = enabled ? "Turn on the journal lock" : "Turn off the journal lock"
        guard await confirmOwner(reason: reason) else { return false }
        preferences.journalLockEnabled = enabled
        // Just confirmed: stay unlocked until the app goes to the background.
        isUnlocked = true
        return true
    }

    /// Confirms the owner for an action that exposes journal content (e.g. export) when the
    /// lock is on and the journal is not already open.
    public func confirmAccess(reason: String) async -> Bool {
        if isOpen { return true }
        return await confirmOwner(reason: reason)
    }

    private func confirmOwner(reason: String) async -> Bool {
        guard !isAuthenticating else { return false }
        isAuthenticating = true
        defer { isAuthenticating = false }
        switch await authenticator.authenticate(reason: reason) {
        case .success:
            lastError = nil
            return true
        case .cancelled:
            lastError = nil
            return false
        case .failed(let message):
            lastError = message
            return false
        }
    }
}
