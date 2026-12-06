import Foundation
import LocalAuthentication

/// Face ID / Touch ID / Optic ID with the device passcode as fallback.
@MainActor
public final class LocalAuthenticator: DeviceAuthenticating {
    public init() {}

    public func availability() -> DeviceAuthAvailability {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            if let code = error.map({ LAError.Code(rawValue: $0.code) }), code == .passcodeNotSet {
                return .unavailable("Set a device passcode in the Settings app to use the lock.")
            }
            return .unavailable(error?.localizedDescription ?? "This device cannot confirm its owner.")
        }
        // biometryType is only filled in after canEvaluatePolicy.
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return .passcode
        }
    }

    public func authenticate(reason: String) async -> DeviceAuthResult {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) ? .success : .failed("Not confirmed.")
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel: return .cancelled
            default: return .failed(error.localizedDescription)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
