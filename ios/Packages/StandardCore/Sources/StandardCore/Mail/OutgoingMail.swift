import Foundation

/// A message the user writes in Life OS, or Claude drafts for them. It leaves the device only
/// when the user taps Send (SMTP) or saves it to their Drafts folder.
public struct OutgoingMail: Codable, Hashable, Sendable {
    public var to: [MailAddress]
    public var cc: [MailAddress]
    public var subject: String
    public var body: String
    /// The message this answers (Message-ID without angle brackets).
    public var inReplyTo: String?
    /// The conversation's message IDs, oldest first (References).
    public var references: [String]

    public init(to: [MailAddress] = [], cc: [MailAddress] = [], subject: String = "", body: String = "", inReplyTo: String? = nil,
                references: [String] = []) {
        self.to = to
        self.cc = cc
        self.subject = subject
        self.body = body
        self.inReplyTo = inReplyTo
        self.references = references
    }

    public static let maxRecipients = 50
    public static let maxSubjectLength = 300
    public static let maxBodyLength = 100_000

    public var recipients: [MailAddress] { to + cc }

    /// What stops it from being sent, in words for the user; nil when it can go.
    public func problem() -> String? {
        if to.isEmpty { return "Add who it goes to." }
        if recipients.count > Self.maxRecipients { return "Send it to at most \(Self.maxRecipients) people at once." }
        if let wrong = recipients.first(where: { !MailComposer.isSendableAddress($0.email) }) {
            return "“\(wrong.email)” is not an address Life OS can send to."
        }
        if subject.count > Self.maxSubjectLength { return "Shorten the subject to \(Self.maxSubjectLength) characters." }
        if body.count > Self.maxBodyLength { return "The message is too long to send from Life OS." }
        return nil
    }
}

/// The To and Cc fields as the user types them: "Anna <anna@example.org>, ben@example.org".
public enum RecipientField {
    /// The addresses, each once, and the parts typed that are not one.
    public static func parse(_ text: String) -> (addresses: [MailAddress], unknown: [String]) {
        var addresses: [MailAddress] = []
        var unknown: [String] = []
        var seen = Set<String>()
        for part in split(text) {
            let piece = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !piece.isEmpty else { continue }
            guard let address = MailHeaders.addresses(piece).first, MailComposer.isSendableAddress(address.email) else {
                unknown.append(piece)
                continue
            }
            if seen.insert(address.email.lowercased()).inserted { addresses.append(address) }
        }
        return (addresses, unknown)
    }

    /// The field's text: "Anna Example <anna@example.org>, ben@example.org".
    public static func text(_ addresses: [MailAddress]) -> String {
        addresses.map { address in
            let name = MailComposer.clean(address.name)
            guard !name.isEmpty else { return address.email }
            let quoted = name.contains(where: { ",;<>\"".contains($0) })
                ? "\"" + name.replacingOccurrences(of: "\"", with: "\\\"") + "\"" : name
            return "\(quoted) <\(address.email)>"
        }.joined(separator: ", ")
    }

    /// Splits at commas and semicolons outside quotes and angle brackets.
    static func split(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var inQuotes = false
        var angle = 0
        var escaped = false
        for char in text {
            if escaped {
                current.append(char)
                escaped = false
                continue
            }
            switch char {
            case "\\" where inQuotes: escaped = true; current.append(char)
            case "\"": inQuotes.toggle(); current.append(char)
            case "<": angle += 1; current.append(char)
            case ">": angle = max(0, angle - 1); current.append(char)
            case ",", ";", "\n":
                if inQuotes || angle > 0 {
                    current.append(char)
                } else {
                    parts.append(current)
                    current = ""
                }
            default: current.append(char)
            }
        }
        parts.append(current)
        return parts
    }
}

/// Replies: who gets them, their subject and how they join the conversation.
public enum MailReply {
    /// Earlier messages a reply names in References.
    public static let maxReferences = 10

    /// "Re: Subject", without stacking prefixes ("Re: Re:", "AW:").
    public static func subject(_ original: String) -> String {
        let trimmed = original.trimmingCharacters(in: .whitespaces)
        let lower = trimmed.lowercased()
        if ["re:", "aw:", "antw:", "sv:", "vs:", "r:"].contains(where: lower.hasPrefix) { return trimmed }
        return trimmed.isEmpty || trimmed == "(No subject)" ? "Re:" : "Re: " + trimmed
    }

    /// A reply to a message that waits for an answer: to its Reply-To or sender.
    public static func to(_ message: MailWaitingMessage, body: String = "") -> OutgoingMail {
        let parent = message.messageID.map { [$0] } ?? []
        var references = message.references ?? []
        references.removeAll { parent.contains($0) }
        return OutgoingMail(to: [message.replyTo ?? message.from], subject: subject(message.subject), body: body,
                            inReplyTo: message.messageID, references: Array((references + parent).suffix(maxReferences)))
    }
}

/// Builds the message itself (RFC 5322 with MIME): UTF-8 text, quoted-printable, encoded
/// words for names and subjects that are not plain ASCII.
public enum MailComposer {
    public static func message(_ mail: OutgoingMail, from: MailAddress, messageID: String, date: Date,
                               timeZone: TimeZone = .current) -> Data {
        var lines: [String] = []
        lines.append(header("Date", dateText(date, timeZone: timeZone)))
        lines.append(addressHeader("From", [from]))
        // A draft can be saved before it has an address.
        if !mail.to.isEmpty { lines.append(addressHeader("To", mail.to)) }
        if !mail.cc.isEmpty { lines.append(addressHeader("Cc", mail.cc)) }
        lines.append(header("Message-ID", "<\(messageID)>"))
        if let parent = mail.inReplyTo, isMessageID(parent) { lines.append(header("In-Reply-To", "<\(parent)>")) }
        let references = mail.references.filter(isMessageID)
        if !references.isEmpty { lines.append(fold("References: " + references.map { "<\($0)>" }.joined(separator: " "))) }
        lines.append(subjectHeader(mail.subject))
        lines.append("MIME-Version: 1.0")
        lines.append("Content-Type: text/plain; charset=utf-8")
        lines.append("Content-Transfer-Encoding: quoted-printable")
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n" + quotedPrintable(mail.body) + "\r\n").utf8)
    }

    /// `<uuid@example.org>` without the brackets, at the sender's domain.
    public static func newMessageID(for sender: String, id: UUID = UUID()) -> String {
        let domain = sender.split(separator: "@").last.map(String.init).flatMap { $0.isEmpty ? nil : $0 } ?? "life-os.invalid"
        return "\(id.uuidString.lowercased())@\(domain.lowercased())"
    }

    /// Plain ASCII addresses with one @: what SMTP takes without extensions.
    public static func isSendableAddress(_ email: String) -> Bool {
        guard MailProvider.isValidAddress(email) else { return false }
        return email.unicodeScalars.allSatisfy { $0.isASCII && $0.value > 32 && $0.value < 127 && !"<>(),;:\\\"[]".unicodeScalars.contains($0) }
    }

    static func isMessageID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 250 && id.unicodeScalars.allSatisfy { $0.isASCII && $0.value > 32 && $0.value < 127 && $0 != "<" && $0 != ">" }
    }

    // MARK: Headers

    static func header(_ name: String, _ value: String) -> String { "\(name): \(value)" }

    static func addressHeader(_ name: String, _ addresses: [MailAddress]) -> String {
        fold(name + ": " + addresses.map(format).joined(separator: ", "))
    }

    /// `Jane Doe <jane@example.org>`, quoted or encoded when the name needs it.
    public static func format(_ address: MailAddress) -> String {
        let name = clean(address.name)
        guard !name.isEmpty else { return address.email }
        if !name.unicodeScalars.allSatisfy({ $0.isASCII && $0.value >= 32 && $0.value < 127 }) {
            return encodedWords(name).joined(separator: " ") + " <\(address.email)>"
        }
        let specials = CharacterSet(charactersIn: "()<>[]:;@\\,.\"")
        if name.unicodeScalars.contains(where: specials.contains) {
            return "\"" + name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\" <\(address.email)>"
        }
        return "\(name) <\(address.email)>"
    }

    static func subjectHeader(_ subject: String) -> String {
        let text = clean(subject)
        if text.unicodeScalars.allSatisfy({ $0.isASCII && $0.value >= 32 && $0.value < 127 }) {
            return fold("Subject: " + text)
        }
        return "Subject: " + encodedWords(text).joined(separator: "\r\n ")
    }

    /// No line breaks or control characters in a header value.
    static func clean(_ text: String) -> String {
        String(text.unicodeScalars.map { $0.value < 32 || $0.value == 127 ? " " : Character($0) })
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    /// `=?UTF-8?B?…?=` words of at most 64 characters (39 bytes each), so a header line with one
    /// stays under 78; a character is never split.
    static func encodedWords(_ text: String) -> [String] {
        var words: [String] = []
        var chunk = Data()
        for character in text {
            let bytes = Data(String(character).utf8)
            if chunk.count + bytes.count > 39, !chunk.isEmpty {
                words.append("=?UTF-8?B?\(chunk.base64EncodedString())?=")
                chunk = Data()
            }
            chunk.append(bytes)
        }
        if !chunk.isEmpty { words.append("=?UTF-8?B?\(chunk.base64EncodedString())?=") }
        return words.isEmpty ? [""] : words
    }

    /// Folds a header at spaces so lines stay under 78 characters where possible.
    static func fold(_ line: String) -> String {
        guard line.count > 78 else { return line }
        var result = ""
        var current = ""
        for word in line.split(separator: " ", omittingEmptySubsequences: false) {
            if current.isEmpty {
                current = String(word)
            } else if current.count + 1 + word.count > 78 {
                result += current + "\r\n"
                current = " " + word
            } else {
                current += " " + word
            }
        }
        return result + current
    }

    /// RFC 5322 date: `Sun, 13 Dec 2026 21:42:00 +0100`.
    public static func dateText(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        return formatter.string(from: date)
    }

    // MARK: Body

    /// Quoted-printable (RFC 2045) with CRLF line ends and lines of at most 76 characters.
    public static func quotedPrintable(_ text: String) -> String {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var out: [String] = []
        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let bytes = Array(String(line).utf8)
            var tokens: [String] = []
            for (index, byte) in bytes.enumerated() {
                let isLast = index == bytes.count - 1
                if byte == UInt8(ascii: "=") || byte < 32 && byte != 9 || byte > 126 || (isLast && (byte == 32 || byte == 9)) {
                    tokens.append(String(format: "=%02X", Int(byte)))
                } else {
                    tokens.append(String(UnicodeScalar(byte)))
                }
            }
            var current = ""
            for token in tokens {
                if current.count + token.count > 75 {
                    out.append(current + "=")
                    current = ""
                }
                current += token
            }
            out.append(current)
        }
        return out.joined(separator: "\r\n")
    }
}

/// A message being written: by the user (kept until sent or discarded) or by Claude
/// (`draft_email`), which only the user can send.
public struct MailDraft: Codable, Hashable, Sendable, Identifiable {
    public enum Author: String, Codable, Hashable, Sendable {
        case user, claude
    }

    public var id: UUID
    /// The mailbox it is sent from; nil means the default one.
    public var accountID: UUID?
    public var mail: OutgoingMail
    /// The waiting message it answers (`MailWaitingMessage.id`).
    public var replyingTo: String?
    public var author: Author
    /// Claude's short word to the user about the draft.
    public var note: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), accountID: UUID? = nil, mail: OutgoingMail, replyingTo: String? = nil, author: Author = .user,
                note: String? = nil, createdAt: Date = Date(), updatedAt: Date? = nil) {
        self.id = id
        self.accountID = accountID
        self.mail = mail
        self.replyingTo = replyingTo
        self.author = author
        self.note = note
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    /// Drafts kept on the device at most; the oldest of the user's own go first.
    public static let maxDrafts = 30

    /// "Reply to Anna" / "To anna@example.org" / "New message".
    public var title: String {
        let first = mail.to.first.map { $0.name.isEmpty ? $0.email : $0.name }
        if replyingTo != nil, let first { return "Reply to \(first)" }
        if let first { return "To \(first)" }
        return "New message"
    }
}

/// Mail settings of this device: the mailbox mail is sent from and the app drafts open in.
public struct MailPreferences: Codable, Hashable, Sendable {
    public var sendingAccountID: UUID?
    public var app: MailApp
    public var recentCount: Int = 4

    public init(sendingAccountID: UUID? = nil, app: MailApp = .automatic) {
        self.sendingAccountID = sendingAccountID
        self.app = app
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sendingAccountID = try container.decodeIfPresent(UUID.self, forKey: .sendingAccountID)
        app = (try? container.decodeIfPresent(MailApp.self, forKey: .app)) ?? .automatic
        recentCount = min(50, max(1, (try? container.decode(Int.self, forKey: .recentCount)) ?? 4))
    }

    /// The mailbox new mail is sent from: the chosen one while it is on, else the first one on.
    public func sendingAccount(in accounts: [MailAccount]) -> MailAccount? {
        let enabled = accounts.filter(\.isEnabled)
        return enabled.first { $0.id == sendingAccountID } ?? enabled.first
    }
}

/// The app Life OS opens to show a draft saved in the mailbox's Drafts folder.
public enum MailApp: String, Codable, Hashable, Sendable, CaseIterable {
    /// Gmail mailboxes in Gmail, Outlook ones in Outlook, others in Mail.
    case automatic
    case appleMail
    case gmail
    case outlook

    public var title: String {
        switch self {
        case .automatic: "Automatic"
        case .appleMail: "Mail"
        case .gmail: "Gmail"
        case .outlook: "Outlook"
        }
    }

    /// The app for a mailbox: automatic picks the provider's own app.
    public func resolved(for account: MailAccount?) -> MailApp {
        guard self == .automatic else { return self }
        if account?.isGmail == true { return .gmail }
        if account?.providerID == "outlook" { return .outlook }
        return .appleMail
    }

    /// Opens the app (its drafts are a tap away).
    public var openURL: URL {
        switch self {
        case .automatic, .appleMail: URL(string: "message://")!
        case .gmail: URL(string: "googlegmail://")!
        case .outlook: URL(string: "ms-outlook://")!
        }
    }

    /// A new message in the app with recipients, subject and text filled in. Without the
    /// conversation headers, so a saved draft is better where it works.
    public func composeURL(_ mail: OutgoingMail) -> URL? {
        let unreserved = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
        func encode(_ text: String) -> String {
            text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
                .addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: unreserved)) ?? ""
        }
        func addresses(_ list: [MailAddress]) -> String {
            list.map(\.email).joined(separator: ",").addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: unreserved + "@,")) ?? ""
        }
        var query: [String] = []
        if !mail.cc.isEmpty { query.append("cc=" + addresses(mail.cc)) }
        query.append("subject=" + encode(mail.subject))
        query.append("body=" + encode(mail.body))
        let rest = query.joined(separator: "&")
        switch self {
        case .automatic, .appleMail: return URL(string: "mailto:\(addresses(mail.to))?\(rest)")
        case .gmail: return URL(string: "googlegmail:///co?to=\(addresses(mail.to))&\(rest)")
        case .outlook: return URL(string: "ms-outlook://compose?to=\(addresses(mail.to))&\(rest)")
        }
    }
}
