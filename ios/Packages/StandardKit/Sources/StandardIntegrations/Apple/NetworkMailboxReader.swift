import Foundation
import Network
import StandardCore

/// IMAP over TLS (port 993) with Network.framework. Signs in, opens the inbox read only
/// (EXAMINE), searches for unanswered mail and fetches only headers with BODY.PEEK, so
/// nothing is marked read or changed. One short connection per check.
public struct NetworkMailboxReader: MailboxReading {
    public static let timeout: TimeInterval = 40

    public init() {}

    public func recentUnanswered(account: MailAccount, credential: MailCredential, since: Date,
                                 calendar: Calendar) async throws -> [IMAPFetchedMessage] {
        try await withThrowingTaskGroup(of: [IMAPFetchedMessage].self) { group in
            group.addTask { try await Self.run(account: account, credential: credential, since: since, calendar: calendar) }
            group.addTask {
                try await Task.sleep(for: .seconds(Self.timeout))
                throw MailError("The mail server did not answer in time.")
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw IMAPError.serverClosed }
            return result
        }
    }

    private static func run(account: MailAccount, credential: MailCredential, since: Date,
                            calendar: Calendar) async throws -> [IMAPFetchedMessage] {
        let connection = IMAPConnection(host: account.host, port: account.port)
        try await connection.open()
        defer { connection.close() }
        try await connection.signIn(account, credential: credential, tag: "a1")
        _ = try await connection.command(IMAP.examineInbox(tag: "a2"), tag: "a2")
        let search: [[UInt8]]
        do {
            search = try await connection.command(IMAP.searchUnanswered(tag: "a3", since: since, calendar: calendar,
                                                                        gmailCategories: account.isGmail), tag: "a3")
        } catch IMAPError.commandFailed where account.isGmail {
            // Without Gmail's own search, the other checks still keep advertising out.
            search = try await connection.command(IMAP.searchUnanswered(tag: "a6", since: since, calendar: calendar), tag: "a6")
        }
        let uids = NeedsReply.uidsToFetch(search.compactMap(IMAPFetchedMessage.searchResult).flatMap { $0 })
        var messages: [IMAPFetchedMessage] = []
        if !uids.isEmpty {
            let responses = try await connection.command(IMAP.fetchHeaders(tag: "a4", uids: uids), tag: "a4")
            messages = try responses.compactMap { try IMAPFetchedMessage.parse($0) }
        }
        try? await connection.send(IMAP.logout(tag: "a5"))
        return messages
    }
}

/// One TLS connection, used by one check at a time.
final class IMAPConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "standard.mail.imap")
    private var reader = IMAPResponseReader()

    init(host: String, port: Int) {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 20
        let parameters = NWParameters(tls: NWProtocolTLS.Options(), tcp: tcp)
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(clamping: port)) ?? .imaps,
                                  using: parameters)
    }

    func open() async throws {
        let once = ResumeOnce()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: once.run { continuation.resume() }
                case .failed(let error), .waiting(let error):
                    once.run { continuation.resume(throwing: MailError("Could not reach the mail server: \(error.localizedDescription)")) }
                case .cancelled: once.run { continuation.resume(throwing: IMAPError.serverClosed) }
                default: break
                }
            }
            connection.start(queue: queue)
        }
    }

    func close() {
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    func send(_ line: String) async throws { try await sendRaw(Data((line + "\r\n").utf8)) }

    func sendRaw(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    /// Reads the greeting and signs in with the password (LOGIN) or token (XOAUTH2).
    func signIn(_ account: MailAccount, credential: MailCredential, tag: String) async throws {
        let greeting = try await nextResponse()
        if let status = IMAPStatusLine(greeting), status.status == .bye { throw IMAPError.signInFailed(status.message) }
        do {
            switch credential {
            case .password(let password):
                _ = try await command(try IMAP.login(tag: tag, username: account.username, password: password), tag: tag)
            case .accessToken(let token):
                _ = try await command(IMAP.authenticateXOAuth2(tag: tag, username: account.username, accessToken: token), tag: tag)
            }
        } catch IMAPError.commandFailed(let text) {
            throw IMAPError.signInFailed(text)
        }
    }

    /// APPEND: the command, then the message once the server answers "+", then the tagged OK.
    func append(_ line: String, literal: Data, tag: String) async throws {
        try await send(line)
        var sent = false
        while true {
            try Task.checkCancellation()
            let response = try await nextResponse()
            if response.first == UInt8(ascii: "+"), !sent {
                sent = true
                try await sendRaw(literal + Data("\r\n".utf8))
                continue
            }
            if let status = IMAPStatusLine(response), status.tag == tag {
                guard status.status == .ok else { throw IMAPError.commandFailed(status.message) }
                return
            }
            if let status = IMAPStatusLine(response), status.tag == "*", status.status == .bye { throw IMAPError.serverClosed }
        }
    }

    /// Sends a command and returns its untagged responses once the tagged OK arrives.
    func command(_ line: String, tag: String) async throws -> [[UInt8]] {
        try await send(line)
        var untagged: [[UInt8]] = []
        while true {
            try Task.checkCancellation()
            let response = try await nextResponse()
            if response.first == UInt8(ascii: "+") {
                // A failed XOAUTH2 sign-in sends a challenge first and expects an empty line.
                try await send("")
                continue
            }
            if let status = IMAPStatusLine(response), status.tag == tag {
                guard status.status == .ok else { throw IMAPError.commandFailed(status.message) }
                return untagged
            }
            if let status = IMAPStatusLine(response), status.tag == "*", status.status == .bye {
                throw IMAPError.serverClosed
            }
            untagged.append(response)
        }
    }

    func nextResponse() async throws -> [UInt8] {
        while true {
            if let response = try reader.next() { return response }
            let data = try await receive()
            try reader.append([UInt8](data))
        }
    }

    private func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(throwing: IMAPError.serverClosed)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }
}

/// Resumes a continuation once, whatever the connection reports afterwards.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ body: () -> Void) {
        lock.lock()
        let first = !done
        done = true
        lock.unlock()
        if first { body() }
    }
}
