// typecheck: apple-only (NSUbiquitousKeyValueStore does not exist on Linux)
import Foundation
import StandardData

/// Mirrors cosmetic preferences through iCloud key-value storage so they follow the user to
/// their other devices. Without an iCloud account the store simply keeps values locally.
@MainActor
public final class UbiquitousKeyValueMirror: KeyValueMirror {
    public var onExternalChange: (([String]) -> Void)?
    private let store = NSUbiquitousKeyValueStore.default
    private var observer: NSObjectProtocol?

    public init() {
        observer = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                          object: store, queue: .main) { [weak self] note in
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
            MainActor.assumeIsolated { self?.onExternalChange?(keys) }
        }
        store.synchronize()
    }

    public func set(_ data: Data, forKey key: String) {
        store.set(data, forKey: key)
    }

    public func data(forKey key: String) -> Data? {
        store.data(forKey: key)
    }
}
