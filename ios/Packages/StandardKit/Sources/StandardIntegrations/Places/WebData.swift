import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StandardCore

/// Reads public data over HTTPS (weather, timetables). A protocol so tests run offline.
public protocol WebDataFetching: Sendable {
    func data(from url: URL) async throws -> Data
}

/// HTTPS only, no cookies or cache, 15 s, at most 2 MB. Sends no identifiers.
public struct URLSessionWebData: WebDataFetching {
    public init() {}

    public func data(from url: URL) async throws -> Data {
        guard url.scheme?.lowercased() == "https" else { throw ToolWriteError("Only secure (https) addresses are used.") }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ToolWriteError(http.statusCode == 429 ? "The service is busy. Try again in a minute."
                                                        : "The service answered with error \(http.statusCode).")
        }
        guard data.count <= 2_000_000 else { throw ToolWriteError("The answer was unexpectedly large.") }
        return data
    }
}
