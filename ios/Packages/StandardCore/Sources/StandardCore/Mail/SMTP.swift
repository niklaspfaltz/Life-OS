import Foundation

/// A mailbox's outgoing server. Only encrypted connections are used: TLS from the start
/// (usually port 465) or STARTTLS before signing in (usually port 587).
public struct SMTPServer: Codable, Hashable, Sendable {
    public enum Security: String, Codable, Hashable, Sendable, CaseIterable {
        case tls
        case startTLS
    }

    public var host: String
    public var port: Int
    public var security: Security

    public init(host: String, port: Int, security: Security) {
        self.host = host
        self.port = port
        self.security = security
    }

    /// The usual security for a port: 465 is TLS from the start, others use STARTTLS.
    public static func security(forPort port: Int) -> Security { port == 465 ? .tls : .startTLS }
}

/// The connection SMTP runs over, one line at a time. On iOS a URLSessionStreamTask; tests use
/// a scripted one.
public protocol SMTPTransport: AnyObject {
    func write(_ data: Data) async throws
    /// The next line from the server, without CRLF.
    func readLine() async throws -> String
    /// Switches the open connection to TLS (after STARTTLS).
    func startTLS() async throws
}

public enum SMTPAuth: Sendable {
    case password(username: String, password: String)
    case xoauth2(username: String, accessToken: String)
}

/// One reply: a three-digit code and its text lines.
public struct SMTPReply: Equatable, Sendable {
    public var code: Int
    public var lines: [String]

    public var text: String { lines.joined(separator: " ").trimmingCharacters(in: .whitespaces) }
}

public enum SMTPError: Error, Equatable, LocalizedError {
    case malformedReply
    case connectionClosed
    case noTLS
    case signInUnsupported
    case signInFailed(String)
    case senderRefused(String)
    case recipientRefused(String, String)
    case refused(String)

    public var errorDescription: String? {
        switch self {
        case .malformedReply: "The outgoing mail server sent an answer Life OS could not read."
        case .connectionClosed: "The outgoing mail server closed the connection."
        case .noTLS: "The outgoing mail server does not offer an encrypted connection, so nothing was sent."
        case .signInUnsupported: "The outgoing mail server offers no sign-in Life OS can use."
        case .signInFailed(let text): text.isEmpty ? "The outgoing mail server did not accept the sign-in." : "The outgoing mail server did not accept the sign-in: \(text)"
        case .senderRefused(let text): "The outgoing mail server refused to send from this address: \(text)"
        case .recipientRefused(let address, let text): "The outgoing mail server refused \(address): \(text)"
        case .refused(let text): "The outgoing mail server refused the message: \(text)"
        }
    }
}

/// Sends one message (RFC 5321): EHLO, STARTTLS where asked, AUTH, MAIL, RCPT, DATA, QUIT.
/// Nothing is sent before the sign-in succeeded on an encrypted connection.
public struct SMTPClient {
    /// The client's name in EHLO: an address literal, as mail apps without a host name use.
    public static let helloName = "[127.0.0.1]"

    public let transport: SMTPTransport

    public init(transport: SMTPTransport) { self.transport = transport }

    public func send(_ message: Data, from sender: String, to recipients: [String], auth: SMTPAuth,
                     security: SMTPServer.Security) async throws {
        guard !recipients.isEmpty else { throw SMTPError.refused("No recipient.") }
        let greeting = try await readReply()
        guard greeting.code == 220 else { throw SMTPError.refused(greeting.text) }
        var capabilities = try await hello()
        if security == .startTLS {
            guard capabilities["STARTTLS"] != nil else { throw SMTPError.noTLS }
            let reply = try await command("STARTTLS")
            guard reply.code == 220 else { throw SMTPError.noTLS }
            try await transport.startTLS()
            capabilities = try await hello()
        }
        try await authenticate(auth, mechanisms: Self.mechanisms(capabilities))

        let mailFrom = try await command("MAIL FROM:<\(try Self.envelope(sender))>")
        guard mailFrom.code == 250 else { throw SMTPError.senderRefused(mailFrom.text) }
        for recipient in recipients {
            let reply = try await command("RCPT TO:<\(try Self.envelope(recipient))>")
            guard reply.code == 250 || reply.code == 251 else {
                _ = try? await command("RSET")
                throw SMTPError.recipientRefused(recipient, reply.text)
            }
        }
        let data = try await command("DATA")
        guard data.code == 354 else { throw SMTPError.refused(data.text) }
        try await transport.write(Self.dotStuffed(message) + Data(".\r\n".utf8))
        let accepted = try await readReply()
        guard accepted.code == 250 else { throw SMTPError.refused(accepted.text) }
        _ = try? await command("QUIT")
    }

    // MARK: Steps

    private func hello() async throws -> [String: [String]] {
        let reply = try await command("EHLO \(Self.helloName)")
        guard reply.code == 250 else { throw SMTPError.refused(reply.text) }
        return Self.capabilities(reply)
    }

    private func authenticate(_ auth: SMTPAuth, mechanisms: Set<String>) async throws {
        switch auth {
        case .password(let username, let password):
            if mechanisms.contains("PLAIN") {
                let token = Data("\0\(username)\0\(password)".utf8).base64EncodedString()
                try check(try await command("AUTH PLAIN \(token)"))
            } else if mechanisms.contains("LOGIN") {
                let start = try await command("AUTH LOGIN")
                guard start.code == 334 else { throw SMTPError.signInFailed(start.text) }
                let user = try await command(Data(username.utf8).base64EncodedString())
                guard user.code == 334 else { throw SMTPError.signInFailed(user.text) }
                try check(try await command(Data(password.utf8).base64EncodedString()))
            } else {
                throw SMTPError.signInUnsupported
            }
        case .xoauth2(let username, let token):
            guard mechanisms.contains("XOAUTH2") else { throw SMTPError.signInUnsupported }
            var reply = try await command("AUTH XOAUTH2 \(OAuth.xoauth2(user: username, accessToken: token))")
            if reply.code == 334 {
                // The server explains the failure in a challenge and waits for an empty line.
                reply = try await command("")
            }
            try check(reply)
        }
    }

    private func check(_ reply: SMTPReply) throws {
        guard reply.code == 235 else { throw SMTPError.signInFailed(reply.text) }
    }

    @discardableResult
    private func command(_ line: String) async throws -> SMTPReply {
        try await transport.write(Data((line + "\r\n").utf8))
        return try await readReply()
    }

    /// Reads `250-…` continuation lines up to the final `250 …`.
    func readReply() async throws -> SMTPReply {
        var lines: [String] = []
        while true {
            let line = try await transport.readLine()
            guard line.count >= 3, let code = Int(line.prefix(3)), (200...599).contains(code) else { throw SMTPError.malformedReply }
            let rest = line.dropFirst(3)
            lines.append(String(rest.dropFirst()))
            if rest.first != "-" { return SMTPReply(code: code, lines: lines) }
            guard lines.count < 200 else { throw SMTPError.malformedReply }
        }
    }

    // MARK: Helpers

    /// EHLO keywords with their parameters, uppercased: ["AUTH": ["PLAIN", "LOGIN"], "STARTTLS": []].
    static func capabilities(_ reply: SMTPReply) -> [String: [String]] {
        var result: [String: [String]] = [:]
        for line in reply.lines.dropFirst() {
            var words = line.uppercased().split(separator: " ").map(String.init)
            guard !words.isEmpty else { continue }
            var keyword = words.removeFirst()
            if keyword.hasPrefix("AUTH=") {
                // The old form "AUTH=LOGIN PLAIN".
                words.insert(String(keyword.dropFirst(5)), at: 0)
                keyword = "AUTH"
            }
            result[keyword, default: []].append(contentsOf: words)
        }
        return result
    }

    static func mechanisms(_ capabilities: [String: [String]]) -> Set<String> { Set(capabilities["AUTH"] ?? []) }

    /// Addresses in MAIL and RCPT: plain ASCII, nothing that could end the command.
    static func envelope(_ address: String) throws -> String {
        guard MailComposer.isSendableAddress(address) else { throw SMTPError.refused("“\(address)” is not a valid address.") }
        return address
    }

    /// Lines starting with "." get a second one (RFC 5321 4.5.2); the message ends with CRLF.
    static func dotStuffed(_ message: Data) -> Data {
        var out = Data()
        out.reserveCapacity(message.count + 64)
        var atLineStart = true
        var previous: UInt8 = 0
        for byte in message {
            if atLineStart, byte == UInt8(ascii: ".") { out.append(UInt8(ascii: ".")) }
            out.append(byte)
            atLineStart = previous == 13 && byte == 10
            previous = byte
        }
        if !(out.count >= 2 && out[out.count - 2] == 13 && out[out.count - 1] == 10) { out.append(contentsOf: [13, 10]) }
        return out
    }
}
