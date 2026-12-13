import Foundation

/// What this install of the app may use. A build installed with a free Apple ID (for example
/// with Sideloadly) is signed without iCloud, Sign in with Apple and push. Those features stay
/// in the app but are not shown until a build that is signed with them is installed.
public struct AppCapabilities: Equatable, Sendable {
    public var iCloud: Bool
    public var signInWithApple: Bool
    public var push: Bool

    public init(iCloud: Bool, signInWithApple: Bool, push: Bool) {
        self.iCloud = iCloud
        self.signInWithApple = signInWithApple
        self.push = push
    }

    public static let all = AppCapabilities(iCloud: true, signInWithApple: true, push: true)

    /// From the provisioning profile the app was installed with (`embedded.mobileprovision`).
    /// Without one (App Store, TestFlight, Simulator) everything the app declares is available;
    /// a profile that cannot be read changes nothing either.
    public static func from(provisioningProfile data: Data?) -> AppCapabilities {
        guard let data, let entitlements = entitlements(inProfile: data) else { return .all }
        return AppCapabilities(
            iCloud: entitlements["com.apple.developer.icloud-services"] != nil
                || entitlements["com.apple.developer.icloud-container-identifiers"] != nil,
            signInWithApple: entitlements["com.apple.developer.applesignin"] != nil,
            push: entitlements["aps-environment"] != nil)
    }

    /// The profile is a signed message with its property list inside as plain XML.
    static func entitlements(inProfile data: Data) -> [String: Any]? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil),
              let profile = plist as? [String: Any] else { return nil }
        return profile["Entitlements"] as? [String: Any]
    }
}
