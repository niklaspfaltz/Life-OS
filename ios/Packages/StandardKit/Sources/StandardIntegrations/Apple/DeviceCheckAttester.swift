import CryptoKit
import DeviceCheck
import Foundation

/// `DCAppAttestService` behind `AppAttesting`.
public final class DeviceCheckAttester: AppAttesting {
    public init() {}

    public var isSupported: Bool { DCAppAttestService.shared.isSupported }

    public func generateKey() async throws -> String {
        try await DCAppAttestService.shared.generateKey()
    }

    public func attestKey(_ keyID: String, challenge: Data) async throws -> Data {
        try await DCAppAttestService.shared.attestKey(keyID, clientDataHash: Data(SHA256.hash(data: challenge)))
    }

    public func generateAssertion(_ keyID: String, clientData: Data) async throws -> Data {
        try await DCAppAttestService.shared.generateAssertion(keyID, clientDataHash: Data(SHA256.hash(data: clientData)))
    }
}
