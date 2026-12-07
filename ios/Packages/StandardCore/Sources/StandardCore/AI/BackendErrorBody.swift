import Foundation

/// `{ "error": "...", "message": "..." }` returned by the STANDARD server with non-2xx responses.
public struct BackendErrorBody: Codable, Hashable, Sendable {
    public var error: String
    public var message: String?
}
