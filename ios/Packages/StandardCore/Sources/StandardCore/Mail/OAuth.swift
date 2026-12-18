import Foundation

/// Mail providers that sign in with OAuth 2.0 (authorization code with PKCE, public client:
/// no client secret). Client IDs come from the build settings (xcconfig), never from code.
public enum OAuthProviderID: String, Codable, Hashable, Sendable, CaseIterable {
    case google, microsoft
}

public struct OAuthConfiguration: Equatable, Sendable {
    public let provider: OAuthProviderID
    public let clientID: String
    public let authorizeURL: URL
    public let tokenURL: URL
    public let scopes: [String]
    public let redirectURI: String

    /// The scheme ASWebAuthenticationSession waits for.
    public var callbackScheme: String { String(redirectURI.prefix { $0 != ":" }) }

    /// nil when no client ID is set: the provider is then not offered.
    public static func make(_ provider: OAuthProviderID, clientID: String?, bundleID: String) -> OAuthConfiguration? {
        guard let clientID = clientID?.trimmingCharacters(in: .whitespaces), !clientID.isEmpty, !clientID.hasPrefix("$(") else { return nil }
        switch provider {
        case .google:
            // iOS clients redirect to the reversed client ID.
            let reversed = clientID.split(separator: ".").reversed().joined(separator: ".")
            return OAuthConfiguration(provider: .google, clientID: clientID,
                                      authorizeURL: URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
                                      tokenURL: URL(string: "https://oauth2.googleapis.com/token")!,
                                      scopes: ["https://mail.google.com/"], redirectURI: reversed + ":/oauth2redirect")
        case .microsoft:
            return OAuthConfiguration(provider: .microsoft, clientID: clientID,
                                      authorizeURL: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize")!,
                                      tokenURL: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/token")!,
                                      scopes: ["https://outlook.office.com/IMAP.AccessAsUser.All", "https://outlook.office.com/SMTP.Send", "offline_access"],
                                      redirectURI: "msauth.\(bundleID)://auth")
        }
    }

    public func authorizationURL(state: String, pkce: PKCE, loginHint: String?) -> URL {
        var components = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false)!
        var items = [URLQueryItem(name: "client_id", value: clientID),
                     URLQueryItem(name: "response_type", value: "code"),
                     URLQueryItem(name: "redirect_uri", value: redirectURI),
                     URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
                     URLQueryItem(name: "state", value: state),
                     URLQueryItem(name: "code_challenge", value: pkce.challenge),
                     URLQueryItem(name: "code_challenge_method", value: "S256")]
        if provider == .google {
            items.append(URLQueryItem(name: "access_type", value: "offline"))
            items.append(URLQueryItem(name: "prompt", value: "consent"))
        }
        if let loginHint, !loginHint.isEmpty { items.append(URLQueryItem(name: "login_hint", value: loginHint)) }
        components.queryItems = items
        return components.url!
    }

    /// The code from the redirect, after checking `state`.
    public func code(from callback: URL, state: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = item("error") { throw OAuthError.denied(item("error_description") ?? error) }
        guard item("state") == state else { throw OAuthError.stateMismatch }
        guard let code = item("code"), !code.isEmpty else { throw OAuthError.invalidResponse }
        return code
    }

    public func tokenRequestBody(code: String, verifier: String) -> Data {
        Self.form(["grant_type": "authorization_code", "code": code, "redirect_uri": redirectURI, "client_id": clientID,
                   "code_verifier": verifier])
    }

    public func refreshRequestBody(refreshToken: String) -> Data {
        var fields = ["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": clientID]
        if provider == .microsoft { fields["scope"] = scopes.joined(separator: " ") }
        return Self.form(fields)
    }

    static func form(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").utf8)
    }
}

public enum OAuthError: Error, Equatable, LocalizedError {
    case denied(String)
    case stateMismatch
    case invalidResponse
    case signInExpired

    public var errorDescription: String? {
        switch self {
        case .denied(let text): "Sign-in was not completed: \(text)"
        case .stateMismatch: "The sign-in answer did not match the request. Try again."
        case .invalidResponse: "The sign-in service sent an answer Life OS could not read."
        case .signInExpired: "The sign-in has expired. Sign in again in Settings → Mail."
        }
    }
}

/// Proof Key for Code Exchange (RFC 7636), S256.
public struct PKCE: Equatable, Sendable {
    public let verifier: String
    public let challenge: String

    /// `random` must be at least 32 bytes from a secure random source.
    public init(random: [UInt8]) {
        verifier = OAuth.base64URL(Data(random))
        challenge = OAuth.base64URL(Data(SHA256Digest.hash(Array(verifier.utf8))))
    }
}

public struct OAuthTokens: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date

    public init(accessToken: String, refreshToken: String?, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    /// A token endpoint answer. A refresh answer without a new refresh token keeps `previous`'s.
    public static func parse(_ data: Data, now: Date, previous: OAuthTokens? = nil) throws -> OAuthTokens {
        struct Body: Decodable {
            var access_token: String?
            var refresh_token: String?
            var expires_in: Double?
            var error: String?
            var error_description: String?
        }
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else { throw OAuthError.invalidResponse }
        if let error = body.error {
            throw error == "invalid_grant" ? OAuthError.signInExpired : OAuthError.denied(body.error_description ?? error)
        }
        guard let access = body.access_token, !access.isEmpty else { throw OAuthError.invalidResponse }
        return OAuthTokens(accessToken: access, refreshToken: body.refresh_token ?? previous?.refreshToken,
                           expiresAt: now.addingTimeInterval(max(60, body.expires_in ?? 3600)))
    }

    /// Refresh a minute early.
    public func isValid(now: Date) -> Bool { expiresAt.timeIntervalSince(now) > 60 }
}

public enum OAuth {
    /// The SASL XOAUTH2 initial response.
    public static func xoauth2(user: String, accessToken: String) -> String {
        Data("user=\(user)\u{01}auth=Bearer \(accessToken)\u{01}\u{01}".utf8).base64EncodedString()
    }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
