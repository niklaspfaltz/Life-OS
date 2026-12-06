import Foundation

/// Apple App Attest (DeviceCheck): proves to the STANDARD server that requests come from this
/// app on a genuine Apple device. The key lives in the Secure Enclave and never leaves it.
/// Simulators and some devices are not supported; the server then decides whether to accept
/// the app without it (`APP_ATTEST=optional`) or not (`required`).
public protocol AppAttesting: AnyObject, Sendable {
    var isSupported: Bool { get }
    /// Creates a new key and returns its identifier (base64).
    func generateKey() async throws -> String
    /// Attests `keyID`; the attestation covers SHA-256 of `challenge`.
    func attestKey(_ keyID: String, challenge: Data) async throws -> Data
    /// Signs SHA-256 of `clientData` with `keyID`.
    func generateAssertion(_ keyID: String, clientData: Data) async throws -> Data
}

/// Sent with Sign in with Apple when the device supports App Attest.
struct AttestationBody: Encodable, Sendable {
    var keyId: String
    var attestationObject: String
    var challenge: String
}

enum Base64URL {
    static func decode(_ text: String) -> Data? {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let padding = (4 - base64.count % 4) % 4
        base64.append(String(repeating: "=", count: padding))
        return Data(base64Encoded: base64)
    }
}

/// The bytes an assertion covers: method, path and exact body, as the server rebuilds them
/// (`backend/src/attest/guard.ts`).
enum AssertionClientData {
    static func make(method: String, path: String, body: Data?) -> Data {
        var data = Data("\(method.uppercased()) \(path)\n".utf8)
        if let body { data.append(body) }
        return data
    }
}
