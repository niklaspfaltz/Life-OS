import Foundation

/// A message that seems to wait for the user's answer, as shown on Home. Only sender,
/// subject, time and the headers a reply needs: no message text is fetched. Claude sees the
/// sender, subject and time only where the user lets it read Mail.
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
    /// Where answers go when it is not the sender (Reply-To).
    public var replyTo: MailAddress?
    /// The conversation's earlier message IDs (References), oldest first.
    public var references: [String]?

    public init(accountID: UUID, uid: UInt32, from: MailAddress, subject: String, received: Date, isUnread: Bool, isDirect: Bool,
                messageID: String?, replyTo: MailAddress? = nil, references: [String]? = nil) {
        self.accountID = accountID
        self.uid = uid
        self.from = from
        self.subject = subject
        self.received = received
        self.isUnread = isUnread
        self.isDirect = isDirect
        self.messageID = messageID
        self.replyTo = replyTo
        self.references = references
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
/// person (not spam, advertising, a newsletter, list, notification or auto-reply), within the
/// last two weeks. Only important mail should reach Home and the day plan.
public enum NeedsReply {
    public static let windowDays = 14
    public static let maxMessages = 50

    public enum Reason: String, Equatable, Sendable {
        case answered, deleted, draft, junk, spam, tooOld, fromYou, automated, mailingList, bulk, noReplySender, noSender
    }

    public static func assess(headers: MailHeaders, flags: [String], received: Date, ownAddresses: Set<String>, now: Date) -> Reason? {
        let flagSet = Set(flags.map { $0.lowercased() })
        if flagSet.contains("\\answered") || flagSet.contains("$forwarded") { return .answered }
        if flagSet.contains("\\deleted") { return .deleted }
        if flagSet.contains("\\draft") { return .draft }
        if flagSet.contains("$junk") || flagSet.contains("junk") { return .junk }
        if isSpam(headers) { return .spam }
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
        if isBulk(headers) { return .bulk }
        if isNoReply(from.email) { return .noReplySender }
        return nil
    }

    /// The verdict a spam filter wrote into the message: SpamAssassin, Rspamd, GMX and WEB.DE,
    /// Microsoft 365 and Outlook.com.
    static func isSpam(_ headers: MailHeaders) -> Bool {
        func starts(_ name: String, _ prefixes: String...) -> Bool {
            guard let value = headers.value(name)?.trimmingCharacters(in: .whitespaces).lowercased() else { return false }
            return prefixes.contains { value.hasPrefix($0) }
        }
        if starts("x-spam-flag", "yes") || starts("x-spam-status", "yes") || starts("x-spam", "yes", "true") { return true }
        if starts("x-spamd-result", "default: true", "default:true") { return true }
        if let results = headers.value("x-ui-filterresults")?.lowercased(),
           results.split(separator: ";").contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("junk:") }) { return true }
        if let scl = headers.value("x-ms-exchange-organization-scl").flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }),
           scl >= 5 { return true }
        if let report = headers.value("x-forefront-antispam-report").map(fields) {
            if ["SPM", "SKS", "SKB", "BLK"].contains(report["SFV"] ?? "") { return true }
            if spamCategories.contains(report["CAT"] ?? "") { return true }
            if let scl = report["SCL"].flatMap({ Int($0) }), scl >= 5 { return true }
        }
        return false
    }

    /// Mass mail that slipped past list headers: Microsoft's bulk rating, certified bulk
    /// senders, campaign headers and newsletter software.
    static func isBulk(_ headers: MailHeaders) -> Bool {
        if let rating = headers.value("x-microsoft-antispam").map(fields), let bcl = rating["BCL"].flatMap({ Int($0) }), bcl >= 4 {
            return true
        }
        if headers.value("x-forefront-antispam-report").map(fields)?["CAT"] == "BULK" { return true }
        if ["x-csa-complaints", "x-mc-user", "x-campaign", "x-campaignid"].contains(where: headers.has) { return true }
        if let mailer = headers.value("x-mailer")?.lowercased(), bulkMailers.contains(where: mailer.contains) { return true }
        return false
    }

    static let spamCategories: Set<String> = ["SPM", "HSPM", "PHSH", "HPHSH", "HPHISH", "MALW", "SPOOF", "DIMP", "GIMP", "UIMP",
                                              "AMP", "SAP", "OSPM", "INTOS"]
    static let bulkMailers = ["mailchimp", "cleverreach", "rapidmail", "newsletter2go", "sendinblue", "brevo", "klaviyo", "mailerlite",
                              "acymailing", "phplist", "mailpoet", "getresponse", "activecampaign", "constant contact", "campaign monitor"]

    /// `SFV:SPM;CAT:BULK; SCL:5` → ["SFV": "SPM", "CAT": "BULK", "SCL": "5"] (keys and values uppercased).
    static func fields(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for part in text.split(separator: ";") {
            let pieces = part.split(separator: ":", maxSplits: 1)
            guard pieces.count == 2 else { continue }
            let key = pieces[0].trimmingCharacters(in: .whitespaces).uppercased()
            if result[key] == nil { result[key] = pieces[1].trimmingCharacters(in: .whitespaces).uppercased() }
        }
        return result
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
            let replyTo = headers.replyTo.first { $0.email.lowercased() != from.email.lowercased() }
            var references = headers.references
            if references.isEmpty, let parent = headers.inReplyTo { references = [parent] }
            return MailWaitingMessage(accountID: account.id, uid: message.uid, from: from,
                                      subject: subject.isEmpty ? "(No subject)" : subject, received: received,
                                      isUnread: !message.flags.contains { $0.lowercased() == "\\seen" },
                                      isDirect: own.isEmpty || headers.to.contains { own.contains($0.email.lowercased()) },
                                      messageID: headers.messageID, replyTo: replyTo,
                                      references: references.isEmpty ? nil : Array(references.suffix(MailReply.maxReferences)))
        }
        return sorted(found)
    }

    public static func sorted(_ messages: [MailWaitingMessage]) -> [MailWaitingMessage] {
        messages.sorted { ($0.isDirect ? 1 : 0, $0.received) > ($1.isDirect ? 1 : 0, $1.received) }
    }

    /// The UIDs to fetch: the newest `maxMessages` of a search result.
    public static func uidsToFetch(_ uids: [UInt32]) -> [UInt32] { Array(uids.sorted().suffix(maxMessages)) }
}
