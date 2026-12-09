import Foundation

/// A message that seems to wait for the user's answer, as shown on Home. Only sender,
/// subject and time: no message text is fetched, and none of it is sent to Claude.
public struct MailWaitingMessage: Codable, Hashable, Sendable, Identifiable {
    public var accountID: UUID
    public var uid: UInt32
    public var from: MailAddress
    public var subject: String
    public var received: Date
    public var isUnread: Bool
    /// The user is in To (not only Cc).
    public var isDirect: Bool
    public var messageID: String?

    public init(accountID: UUID, uid: UInt32, from: MailAddress, subject: String, received: Date, isUnread: Bool, isDirect: Bool,
                messageID: String?) {
        self.accountID = accountID
        self.uid = uid
        self.from = from
        self.subject = subject
        self.received = received
        self.isUnread = isUnread
        self.isDirect = isDirect
        self.messageID = messageID
    }

    public var id: String { "\(accountID.uuidString)-\(uid)" }

    /// Opens the message in Apple Mail when it is there too (`message://<id>`).
    public var mailAppURL: URL? {
        guard let messageID, !messageID.isEmpty else { return nil }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "<>/?#%")
        guard let encoded = ("<" + messageID + ">").addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "message://" + encoded)
    }
}

/// Decides whether a message waits for a reply. A heuristic: not answered, sent to you by a
/// person (not a newsletter, list, notification or auto-reply), within the last two weeks.
public enum NeedsReply {
    public static let windowDays = 14
    public static let maxMessages = 50

    public enum Reason: String, Equatable, Sendable {
        case answered, deleted, draft, junk, tooOld, fromYou, automated, mailingList, noReplySender, noSender
    }

    public static func assess(headers: MailHeaders, flags: [String], received: Date, ownAddresses: Set<String>, now: Date) -> Reason? {
        let flagSet = Set(flags.map { $0.lowercased() })
        if flagSet.contains("\\answered") || flagSet.contains("$forwarded") { return .answered }
        if flagSet.contains("\\deleted") { return .deleted }
        if flagSet.contains("\\draft") { return .draft }
        if flagSet.contains("$junk") || flagSet.contains("junk") { return .junk }
        if now.timeIntervalSince(received) > TimeInterval(windowDays) * 86_400 { return .tooOld }
        guard let from = headers.from else { return .noSender }
        if ownAddresses.contains(from.email.lowercased()) { return .fromYou }
        if let auto = headers.value("auto-submitted")?.lowercased(), !auto.hasPrefix("no") { return .automated }
        if let precedence = headers.value("precedence")?.lowercased(),
           ["bulk", "list", "junk", "auto_reply"].contains(where: precedence.contains) { return .automated }
        if headers.has("x-autoreply") { return .automated }
        if let suppress = headers.value("x-auto-response-suppress")?.lowercased(), suppress.contains("all") || suppress.contains("oof") {
            return .automated
        }
        if headers.value("return-path")?.trimmingCharacters(in: .whitespaces) == "<>" { return .automated }
        if headers.has("list-id") || headers.has("list-unsubscribe") { return .mailingList }
        if isNoReply(from.email) { return .noReplySender }
        return nil
    }

    static let noReplyNames = ["noreply", "no-reply", "no_reply", "donotreply", "do-not-reply", "do_not_reply", "mailer-daemon",
                               "postmaster", "notification", "notifications", "notify", "newsletter", "bounce", "bounces", "alerts"]

    static func isNoReply(_ email: String) -> Bool {
        let local = email.lowercased().split(separator: "@").first.map(String.init) ?? ""
        return noReplyNames.contains { local == $0 || local.hasPrefix($0 + "+") || local.hasPrefix($0 + ".") || local.hasPrefix($0 + "-") }
            || local.contains("noreply") || local.contains("no-reply") || local.contains("donotreply")
    }

    /// The waiting messages of one mailbox from fetched headers, newest and direct ones first.
    public static func waiting(_ messages: [IMAPFetchedMessage], account: MailAccount, now: Date) -> [MailWaitingMessage] {
        let own = account.ownAddresses
        let found = messages.compactMap { message -> MailWaitingMessage? in
            let headers = MailHeaders(message.header)
            let received = message.internalDate ?? now
            guard assess(headers: headers, flags: message.flags, received: received, ownAddresses: own, now: now) == nil,
                  let from = headers.from else { return nil }
            let subject = headers.subject.trimmingCharacters(in: .whitespacesAndNewlines)
            return MailWaitingMessage(accountID: account.id, uid: message.uid, from: from,
                                      subject: subject.isEmpty ? "(No subject)" : subject, received: received,
                                      isUnread: !message.flags.contains { $0.lowercased() == "\\seen" },
                                      isDirect: own.isEmpty || headers.to.contains { own.contains($0.email.lowercased()) },
                                      messageID: headers.messageID)
        }
        return sorted(found)
    }

    public static func sorted(_ messages: [MailWaitingMessage]) -> [MailWaitingMessage] {
        messages.sorted { ($0.isDirect ? 1 : 0, $0.received) > ($1.isDirect ? 1 : 0, $1.received) }
    }

    /// The UIDs to fetch: the newest `maxMessages` of a search result.
    public static func uidsToFetch(_ uids: [UInt32]) -> [UInt32] { Array(uids.sorted().suffix(maxMessages)) }
}
