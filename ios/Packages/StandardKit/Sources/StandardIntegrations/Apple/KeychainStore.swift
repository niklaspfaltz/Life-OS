import Foundation
import Security

/// The device session token in the Keychain (this device only, never synced or backed up
/// to another device). Implements `SecretStore` for `BackendClient`.
public final class KeychainStore: SecretStore, @unchecked Sendable {
    private let service: String
    private let lock = NSLock()

    public init(service: String = (Bundle.main.bundleIdentifier ?? "STANDARD") + ".secrets") {
        self.service = service
    }

    public func data(for key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    public func set(_ data: Data?, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        let query = baseQuery(key)
        guard let data else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let attributes: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(insert as CFDictionary, nil)
        }
    }

    private func baseQuery(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key]
    }
}
