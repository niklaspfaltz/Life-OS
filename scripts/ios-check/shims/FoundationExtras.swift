// Linux stand-ins for Darwin-only Foundation API used by StandardKit. Type-checking only.
import Foundation

extension FileManager {
    func containerURL(forSecurityApplicationGroupIdentifier groupIdentifier: String) -> URL? { nil }
}

final class NSFileCoordinator {
    init(filePresenter: Any?) {}
    struct WritingOptions: OptionSet { let rawValue: Int }
    func coordinate(writingItemAt url: URL, options: WritingOptions = [], error: UnsafeMutablePointer<NSError?>?, byAccessor writer: (URL) -> Void) {
        writer(url)
    }
}
