import CloudKit
import Foundation

/// Whether iCloud sync can work right now (shown in Settings → iCloud).
public enum CloudAccountStatus: Equatable, Sendable {
    case available, noAccount, restricted, temporarilyUnavailable, unknown

    public static func current() async -> CloudAccountStatus {
        guard let identifier = Bundle.main.object(forInfoDictionaryKey: "StandardCloudKitContainer") as? String, !identifier.isEmpty else {
            return .unknown
        }
        do {
            switch try await CKContainer(identifier: identifier).accountStatus() {
            case .available: return .available
            case .noAccount: return .noAccount
            case .restricted: return .restricted
            case .temporarilyUnavailable: return .temporarilyUnavailable
            default: return .unknown
            }
        } catch {
            return .unknown
        }
    }

    public var title: String {
        switch self {
        case .available: "Signed in to iCloud"
        case .noAccount: "No iCloud account on this device"
        case .restricted: "iCloud is restricted on this device"
        case .temporarilyUnavailable: "iCloud is temporarily unavailable"
        case .unknown: "iCloud status unknown"
        }
    }
}
