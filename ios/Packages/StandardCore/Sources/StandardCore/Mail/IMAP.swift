import Foundation

/// The small part of IMAP (RFC 9051 / 3501) STANDARD needs: sign in, open the inbox read only
/// (EXAMINE), search for unanswered mail and fetch its headers without marking it read
/// (BODY.PEEK). Only when the user asks does it write: a draft into Drafts, a copy of mail sent
/// from Life OS into Sent, and the Answered flag on the message they replied to.
public enum IMAP {
    /// `"…"` with `\` and `"` escaped. Refuses CR, LF and NUL, which cannot be quoted.
    public static func quoted(_ text: String) throws -> String {
        guard !text.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\n" || $0 == "\0" }) else { throw IMAPError.invalidArgument }
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    public static func login(tag: String, username: String, password: String) throws -> String {
        "\(tag) LOGIN \(try quoted(username)) \(try quoted(password))"
    }

    /// SASL XOAUTH2 with the initial response inline (Gmail and Outlook support SASL-IR).
    public static func authenticateXOAuth2(tag: String, username: String, accessToken: String) -> String {
        "\(tag) AUTHENTICATE XOAUTH2 \(OAuth.xoauth2(user: username, accessToken: accessToken))"
    }

    /// Read only: flags such as \Seen stay as they are.
    public static func examineInbox(tag: String) -> String { "\(tag) EXAMINE INBOX" }

    /// Unanswered, not deleted, not drafts, since `day`. In Gmail also not in the Promotions or
    /// Social category (Gmail's own search, X-GM-RAW).
    public static func searchUnanswered(tag: String, since day: Date, calendar: Calendar, gmailCategories: Bool = false) -> String {
        let base = "\(tag) UID SEARCH UNANSWERED UNDELETED UNDRAFT SINCE \(searchDate(day, calendar: calendar))"
        return gmailCategories ? base + " X-GM-RAW \"-category:promotions -category:social\"" : base
    }

    public static let headerFields = ["FROM", "TO", "CC", "REPLY-TO", "SUBJECT", "MESSAGE-ID", "IN-REPLY-TO", "REFERENCES",
                                      "LIST-ID", "LIST-UNSUBSCRIBE", "AUTO-SUBMITTED", "PRECEDENCE", "X-AUTO-RESPONSE-SUPPRESS",
                                      "X-AUTOREPLY", "RETURN-PATH",
                                      // Spam filters' verdicts and signs of mass mailing (see NeedsReply).
                                      "X-SPAM-FLAG", "X-SPAM-STATUS", "X-SPAM", "X-SPAMD-RESULT", "X-UI-FILTERRESULTS",
                                      "X-MS-EXCHANGE-ORGANIZATION-SCL", "X-FOREFRONT-ANTISPAM-REPORT", "X-MICROSOFT-ANTISPAM",
                                      "X-CSA-COMPLAINTS", "X-MC-USER", "X-CAMPAIGN", "X-CAMPAIGNID", "X-MAILER"]

    public static func fetchHeaders(tag: String, uids: [UInt32]) -> String {
        "\(tag) UID FETCH \(uids.map(String.init).joined(separator: ",")) (UID FLAGS INTERNALDATE BODY.PEEK[HEADER.FIELDS (\(headerFields.joined(separator: " ")))])"
    }

    public static func logout(tag: String) -> String { "\(tag) LOGOUT" }

    // MARK: Writing, only when the user asks

    /// Every mailbox with its attributes, to find Drafts and Sent.
    public static func list(tag: String) -> String { "\(tag) LIST \"\" \"*\"" }

    /// Opens the inbox read-write, to mark an answered message.
    public static func selectInbox(tag: String) -> String { "\(tag) SELECT INBOX" }

    public static func markAnswered(tag: String, uid: UInt32) -> String { "\(tag) UID STORE \(uid) +FLAGS.SILENT (\\Answered)" }

    /// `APPEND "Drafts" (\Draft \Seen) {123}`: the message follows as a literal once the server
    /// answers with "+".
    public static func append(tag: String, mailbox: String, flags: [String], size: Int) throws -> String {
        "\(tag) APPEND \(try quoted(mailbox)) (\(flags.joined(separator: " "))) {\(size)}"
    }

    public enum FolderRole: String, Sendable {
        case drafts = "\\Drafts"
        case sent = "\\Sent"

        /// Names used where the server does not mark the folder (RFC 6154), in modified UTF-7.
        var names: [String] {
            switch self {
            case .drafts: ["Drafts", "Draft", "Entw&APw-rfe", "INBOX.Drafts", "INBOX/Drafts", "INBOX.Entw&APw-rfe", "[Gmail]/Drafts",
                           "[Google Mail]/Drafts", "Brouillons", "Concepts", "Bozze", "Borradores"]
            case .sent: ["Sent", "Sent Items", "Sent Messages", "Sent Mail", "Gesendet", "Gesendete Objekte", "Gesendete Elemente",
                         "Gesendete Nachrichten", "INBOX.Sent", "INBOX/Sent", "INBOX.Gesendet", "[Gmail]/Sent Mail",
                         "[Google Mail]/Sent Mail", "Envoy&AOk-s", "Inviata", "Enviados"]
            }
        }
    }

    /// The folder for drafts or sent mail: the one the server marks, else a usual name.
    public static func folder(_ role: FolderRole, in mailboxes: [IMAPMailbox]) -> String? {
        let usable = mailboxes.filter { !$0.attributes.contains { $0.caseInsensitiveCompare("\\Noselect") == .orderedSame } }
        if let marked = usable.first(where: { $0.attributes.contains { $0.caseInsensitiveCompare(role.rawValue) == .orderedSame } }) {
            return marked.name
        }
        for name in role.names {
            if let match = usable.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return match.name }
        }
        return nil
    }

    /// `1-Dec-2026` (RFC 3501 date, English month names).
    public static func searchDate(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let month = months[max(0, min(11, (parts.month ?? 1) - 1))]
        return "\(parts.day ?? 1)-\(month)-\(parts.year ?? 1970)"
    }

    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// `" 1-Dec-2026 10:00:00 +0100"`.
    public static func parseInternalDate(_ text: String) -> Date? {
        let pieces = text.trimmingCharacters(in: .whitespaces).split(separator: " ")
        guard pieces.count == 3 else { return nil }
        let dayParts = pieces[0].split(separator: "-")
        let timeParts = pieces[1].split(separator: ":").compactMap { Int($0) }
        guard dayParts.count == 3, let day = Int(dayParts[0]), let year = Int(dayParts[2]),
              let month = months.firstIndex(where: { $0.caseInsensitiveCompare(dayParts[1]) == .orderedSame }),
              timeParts.count == 3, let offset = Self.zoneOffset(String(pieces[2])),
              let zone = TimeZone(secondsFromGMT: offset) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: year, month: month + 1, day: day,
                                                  hour: timeParts[0], minute: timeParts[1], second: timeParts[2]))
    }

    static func zoneOffset(_ text: String) -> Int? {
        guard text.count == 5, let sign = text.first, sign == "+" || sign == "-", let value = Int(text.dropFirst()) else { return nil }
        let seconds = (value / 100) * 3600 + (value % 100) * 60
        return sign == "-" ? -seconds : seconds
    }
}

public enum IMAPError: Error, Equatable, LocalizedError {
    case invalidArgument
    case malformedResponse
    case tooLarge
    case signInFailed(String)
    case commandFailed(String)
    case serverClosed

    public var errorDescription: String? {
        switch self {
        case .invalidArgument: "The user name or password contains characters that cannot be sent."
        case .malformedResponse: "The mail server sent an answer Life OS could not read."
        case .tooLarge: "The mail server sent more than Life OS reads at once."
        case .signInFailed(let text): text.isEmpty ? "Sign-in failed. Check the address and password." : "Sign-in failed: \(text)"
        case .commandFailed(let text): text.isEmpty ? "The mail server refused the request." : "The mail server refused the request: \(text)"
        case .serverClosed: "The mail server closed the connection."
        }
    }
}

/// One item of an IMAP response.
public indirect enum IMAPValue: Equatable, Sendable {
    case atom(String)
    case string(Data)
    case list([IMAPValue])
    case nilValue

    public var text: String? {
        switch self {
        case .atom(let value): value
        case .string(let data): String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        default: nil
        }
    }

    public var data: Data? {
        switch self {
        case .string(let data): data
        case .atom(let value): Data(value.utf8)
        default: nil
        }
    }
}

/// Splits the bytes a server sends into complete responses. A response ends at CRLF, unless
/// the line ends with a literal `{n}`: then n more bytes belong to it first.
public struct IMAPResponseReader: Sendable {
    public static let maxResponseBytes = 4 * 1024 * 1024
    private var buffer: [UInt8] = []

    public init() {}

    public mutating func append(_ bytes: [UInt8]) throws {
        buffer.append(contentsOf: bytes)
        if buffer.count > Self.maxResponseBytes * 2 { throw IMAPError.tooLarge }
    }

    /// The next complete response without its final CRLF, or nil while more bytes are needed.
    public mutating func next() throws -> [UInt8]? {
        var index = 0
        while true {
            guard let lineEnd = Self.crlf(in: buffer, from: index) else {
                if buffer.count > Self.maxResponseBytes { throw IMAPError.tooLarge }
                return nil
            }
            if let length = Self.literalLength(endingAt: lineEnd, in: buffer) {
                guard length <= Self.maxResponseBytes else { throw IMAPError.tooLarge }
                let literalEnd = lineEnd + 2 + length
                guard literalEnd <= buffer.count else { return nil }
                index = literalEnd
                continue
            }
            let response = Array(buffer[..<lineEnd])
            buffer.removeFirst(lineEnd + 2)
            return response
        }
    }

    static func crlf(in bytes: [UInt8], from start: Int) -> Int? {
        var i = start
        while i + 1 < bytes.count {
            if bytes[i] == 13, bytes[i + 1] == 10 { return i }
            i += 1
        }
        return nil
    }

    /// `{123}` or `{123+}` right before `end`.
    static func literalLength(endingAt end: Int, in bytes: [UInt8]) -> Int? {
        guard end > 0, bytes[end - 1] == UInt8(ascii: "}") else { return nil }
        var i = end - 2
        if i >= 0, bytes[i] == UInt8(ascii: "+") { i -= 1 }
        var digits: [UInt8] = []
        while i >= 0, bytes[i] >= 48, bytes[i] <= 57 {
            digits.insert(bytes[i], at: 0)
            i -= 1
        }
        guard i >= 0, bytes[i] == UInt8(ascii: "{"), !digits.isEmpty, digits.count <= 9 else { return nil }
        return Int(String(decoding: digits, as: UTF8.self))
    }
}

/// A response line as text, for status lines: `a1 OK …`, `* SEARCH 4 7`, `+ …`.
public struct IMAPStatusLine: Equatable, Sendable {
    public enum Status: String, Sendable { case ok = "OK", no = "NO", bad = "BAD", bye = "BYE", preauth = "PREAUTH" }

    public let tag: String
    public let status: Status?
    public let text: String

    public init?(_ bytes: [UInt8]) {
        let line = String(decoding: bytes.prefix(2048), as: UTF8.self)
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard let first = parts.first, !first.isEmpty else { return nil }
        tag = first
        status = parts.count > 1 ? Status(rawValue: parts[1].uppercased()) : nil
        text = status != nil ? (parts.count > 2 ? parts[2] : "") : parts.dropFirst().joined(separator: " ")
    }

    /// The human part of the text, without a leading `[CODE]`.
    public var message: String {
        guard text.hasPrefix("["), let close = text.firstIndex(of: "]") else { return text }
        return text[text.index(after: close)...].trimmingCharacters(in: .whitespaces)
    }
}

/// Parses the values of a response (atoms, quoted strings, literals, lists, NIL).
public struct IMAPParser {
    private let bytes: [UInt8]
    private var index = 0
    private var depth = 0

    public init(_ bytes: [UInt8]) { self.bytes = bytes }

    public static func values(_ bytes: [UInt8]) throws -> [IMAPValue] {
        var parser = IMAPParser(bytes)
        var result: [IMAPValue] = []
        while let value = try parser.nextValue() { result.append(value) }
        return result
    }

    mutating func nextValue() throws -> IMAPValue? {
        skipSpaces()
        guard index < bytes.count else { return nil }
        switch bytes[index] {
        case UInt8(ascii: "("):
            index += 1
            depth += 1
            guard depth < 32 else { throw IMAPError.malformedResponse }
            var items: [IMAPValue] = []
            while true {
                skipSpaces()
                guard index < bytes.count else { throw IMAPError.malformedResponse }
                if bytes[index] == UInt8(ascii: ")") {
                    index += 1
                    depth -= 1
                    return .list(items)
                }
                guard let item = try nextValue() else { throw IMAPError.malformedResponse }
                items.append(item)
            }
        case UInt8(ascii: ")"):
            throw IMAPError.malformedResponse
        case UInt8(ascii: "\""):
            index += 1
            var out: [UInt8] = []
            while index < bytes.count {
                let byte = bytes[index]
                if byte == UInt8(ascii: "\\"), index + 1 < bytes.count {
                    out.append(bytes[index + 1])
                    index += 2
                    continue
                }
                index += 1
                if byte == UInt8(ascii: "\"") { return .string(Data(out)) }
                out.append(byte)
            }
            throw IMAPError.malformedResponse
        case UInt8(ascii: "{"):
            guard let close = bytes[index...].firstIndex(of: UInt8(ascii: "}")) else { throw IMAPError.malformedResponse }
            let digits = bytes[(index + 1)..<close].filter { $0 != UInt8(ascii: "+") }
            guard let length = Int(String(decoding: digits, as: UTF8.self)), close + 2 + length <= bytes.count,
                  bytes[close + 1] == 13, bytes[close + 2] == 10 else { throw IMAPError.malformedResponse }
            let start = close + 3
            index = start + length
            return .string(Data(bytes[start..<(start + length)]))
        default:
            var out: [UInt8] = []
            var brackets = 0
            while index < bytes.count {
                let byte = bytes[index]
                if byte == UInt8(ascii: "[") { brackets += 1 }
                if byte == UInt8(ascii: "]") { brackets = max(0, brackets - 1) }
                // "BODY[HEADER.FIELDS (FROM)]" keeps its bracket part, spaces and parentheses included.
                if brackets == 0, byte == UInt8(ascii: " ") || byte == UInt8(ascii: "(") || byte == UInt8(ascii: ")") { break }
                out.append(byte)
                index += 1
            }
            guard !out.isEmpty else { throw IMAPError.malformedResponse }
            let atom = String(decoding: out, as: UTF8.self)
            return atom.uppercased() == "NIL" ? .nilValue : .atom(atom)
        }
    }

    private mutating func skipSpaces() {
        while index < bytes.count, bytes[index] == UInt8(ascii: " ") { index += 1 }
    }
}

/// One line of `LIST`: `* LIST (\HasNoChildren \Drafts) "/" "Drafts"`.
public struct IMAPMailbox: Equatable, Sendable {
    public var name: String
    public var attributes: [String]

    public init(name: String, attributes: [String]) {
        self.name = name
        self.attributes = attributes
    }

    /// Parses `* LIST (…) "/" name`; other responses give nil.
    public static func parse(_ response: [UInt8]) throws -> IMAPMailbox? {
        let values = try IMAPParser.values(response)
        guard values.count >= 5, values[0] == .atom("*"), values[1].text?.uppercased() == "LIST",
              case .list(let flags) = values[2], let name = values[4].text, !name.isEmpty else { return nil }
        return IMAPMailbox(name: name, attributes: flags.compactMap(\.text))
    }
}

/// One message from `UID FETCH (UID FLAGS INTERNALDATE BODY.PEEK[HEADER.FIELDS (…)])`.
public struct IMAPFetchedMessage: Equatable, Sendable {
    public var uid: UInt32
    public var flags: [String]
    public var internalDate: Date?
    public var header: Data

    public init(uid: UInt32, flags: [String], internalDate: Date?, header: Data) {
        self.uid = uid
        self.flags = flags
        self.internalDate = internalDate
        self.header = header
    }

    /// Parses `* 12 FETCH (…)`; other responses give nil.
    public static func parse(_ response: [UInt8]) throws -> IMAPFetchedMessage? {
        let values = try IMAPParser.values(response)
        guard values.count >= 4, values[0] == .atom("*"), values[2].text?.uppercased() == "FETCH",
              case .list(let items) = values[3] else { return nil }
        var uid: UInt32?
        var flags: [String] = []
        var date: Date?
        var header = Data()
        var i = 0
        while i + 1 < items.count {
            let key = items[i].text?.uppercased() ?? ""
            let value = items[i + 1]
            switch key {
            case "UID": uid = value.text.flatMap { UInt32($0) }
            case "FLAGS":
                if case .list(let list) = value { flags = list.compactMap(\.text) }
            case "INTERNALDATE": date = value.text.flatMap(IMAP.parseInternalDate)
            default:
                if key.hasPrefix("BODY[") { header = value.data ?? Data() }
            }
            i += 2
        }
        guard let uid else { return nil }
        return IMAPFetchedMessage(uid: uid, flags: flags, internalDate: date, header: header)
    }

    /// `* SEARCH 4 7 9` → [4, 7, 9]; other responses give nil.
    public static func searchResult(_ response: [UInt8]) -> [UInt32]? {
        let line = String(decoding: response, as: UTF8.self)
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "*", parts[1].uppercased() == "SEARCH" else { return nil }
        return parts.dropFirst(2).compactMap { UInt32($0) }
    }
}
