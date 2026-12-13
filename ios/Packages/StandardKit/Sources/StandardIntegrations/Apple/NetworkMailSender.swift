import Foundation
import Network
import StandardCore

/// Sends mail the user wrote (SMTP, encrypted only) and files it in their mailbox (IMAP
/// APPEND to Drafts or Sent, the Answered flag). Runs only when the user taps Send or Save to
/// Drafts; one short connection each time.
public struct NetworkMailSender: MailSending {
    public static let timeout: TimeInterval = 60

    public init() {}

    public func send(_ message: Data, from sender: String, to recipients: [String], account: MailAccount,
                     credential: MailCredential) async throws {
        let server = account.outgoingServer
        let auth: SMTPAuth = switch credential {
        case .password(let password): .password(username: account.username, password: password)
        case .accessToken(let token): .xoauth2(username: account.username, accessToken: token)
        }
        do {
            try await withMailTimeout(Self.timeout, "The outgoing mail server \(server.host) did not answer in time.") {
                let transport = StreamTaskTransport(host: server.host, port: server.port, tlsFromStart: server.security == .tls)
                defer { transport.close() }
                try await SMTPClient(transport: transport).send(message, from: sender, to: recipients, auth: auth, security: server.security)
            }
        } catch let error as SMTPError {
            throw error
        } catch let error as MailError {
            throw error
        } catch {
            // Network errors name no server: say which one could not be reached.
            throw MailError("Could not reach the outgoing mail server \(server.host):\(server.port). \(error.localizedDescription)")
        }
    }

    public func file(_ message: Data, as role: IMAP.FolderRole, account: MailAccount, credential: MailCredential) async throws {
        try await withMailTimeout(Self.timeout, "The mail server did not answer in time.") {
            let connection = IMAPConnection(host: account.host, port: account.port)
            try await connection.open()
            defer { connection.close() }
            try await connection.signIn(account, credential: credential, tag: "b1")
            let listed = try await connection.command(IMAP.list(tag: "b2"), tag: "b2")
            let mailboxes = try listed.compactMap { try IMAPMailbox.parse($0) }
            guard let folder = IMAP.folder(role, in: mailboxes) else {
                throw MailError(role == .drafts ? "This mailbox has no Drafts folder Life OS could find."
                                                : "This mailbox has no Sent folder Life OS could find.")
            }
            let flags = role == .drafts ? ["\\Draft", "\\Seen"] : ["\\Seen"]
            try await connection.append(try IMAP.append(tag: "b3", mailbox: folder, flags: flags, size: message.count),
                                        literal: message, tag: "b3")
            try? await connection.send(IMAP.logout(tag: "b4"))
        }
    }

    public func markAnswered(uid: UInt32, account: MailAccount, credential: MailCredential) async throws {
        try await withMailTimeout(Self.timeout, "The mail server did not answer in time.") {
            let connection = IMAPConnection(host: account.host, port: account.port)
            try await connection.open()
            defer { connection.close() }
            try await connection.signIn(account, credential: credential, tag: "c1")
            _ = try await connection.command(IMAP.selectInbox(tag: "c2"), tag: "c2")
            _ = try await connection.command(IMAP.markAnswered(tag: "c3", uid: uid), tag: "c3")
            try? await connection.send(IMAP.logout(tag: "c4"))
        }
    }
}

/// Runs `body`, or fails with `message` after `seconds`.
func withMailTimeout(_ seconds: TimeInterval, _ message: String, _ body: @escaping @Sendable () async throws -> Void) async throws {
    try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask { try await body() }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw MailError(message)
        }
        defer { group.cancelAll() }
        _ = try await group.next()
    }
}

/// SMTP's connection: a URLSession stream task, because it can switch to TLS in the middle
/// (STARTTLS), which Network.framework connections cannot.
final class StreamTaskTransport: SMTPTransport, @unchecked Sendable {
    static let timeout: TimeInterval = 30
    static let maxLine = 64 * 1024

    private let session: URLSession
    private let task: URLSessionStreamTask
    private var buffer = Data()

    init(host: String, port: Int, tlsFromStart: Bool) {
        session = URLSession(configuration: .ephemeral)
        task = session.streamTask(withHostName: host, port: port)
        if tlsFromStart { task.startSecureConnection() }
        task.resume()
    }

    func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            task.write(data, timeout: Self.timeout) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    func readLine() async throws -> String {
        let crlf = Data([13, 10])
        while true {
            if let end = buffer.range(of: crlf) {
                let line = buffer.subdata(in: buffer.startIndex..<end.lowerBound)
                buffer.removeSubrange(buffer.startIndex..<end.upperBound)
                return String(decoding: line, as: UTF8.self)
            }
            guard buffer.count < Self.maxLine else { throw SMTPError.malformedReply }
            let (data, atEnd) = try await read()
            if let data, !data.isEmpty {
                buffer.append(data)
            } else if atEnd {
                throw SMTPError.connectionClosed
            }
        }
    }

    func startTLS() async throws { task.startSecureConnection() }

    func close() {
        task.cancel()
        session.invalidateAndCancel()
    }

    private func read() async throws -> (Data?, Bool) {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data?, Bool), Error>) in
            task.readData(ofMinLength: 1, maxLength: Self.maxLine, timeout: Self.timeout) { data, atEnd, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: (data, atEnd)) }
            }
        }
    }
}
