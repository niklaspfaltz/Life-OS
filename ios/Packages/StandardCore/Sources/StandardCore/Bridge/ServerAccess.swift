import Foundation

/// The address of a STANDARD server as the user types it in Settings.
public enum ServerAddress {
    /// The origin of the server, or nil when `input` cannot be one. Adds `https://` when no
    /// scheme is given and drops a pasted `/mcp` (the address Claude uses) and trailing slashes.
    /// Plain http is accepted only for this computer (a development server).
    public static func normalize(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil else { return nil }
        let local = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        guard scheme == "https" || (scheme == "http" && local) else { return nil }
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.lowercased() == "/mcp" { path = "" }
        // The server answers at the root of its origin.
        guard path.isEmpty else { return nil }
        components.scheme = scheme
        components.host = host
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.url
    }
}

/// The account key of a personal server's owner: 25 letters and digits in groups of five
/// (`K7M2Q-9X4TP-…`), without 0, O, 1 and I.
public enum AccountKey {
    static let alphabet = Set("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    public static let length = 25

    /// The key's characters, or nil when `input` cannot be a key. Case, spaces and dashes do not matter.
    public static func normalize(_ input: String) -> String? {
        let characters = input.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard characters.count == length, characters.allSatisfy(alphabet.contains) else { return nil }
        return String(characters)
    }

    /// Groups of five joined by dashes, as the server shows the key.
    public static func formatted(_ key: String) -> String {
        let characters = Array(normalize(key) ?? key)
        return stride(from: 0, to: characters.count, by: 5)
            .map { String(characters[$0..<min($0 + 5, characters.count)]) }
            .joined(separator: "-")
    }
}
