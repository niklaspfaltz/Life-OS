import Foundation

/// What Claude may see of mail once the user turns on Mail under Settings → Claude (it is off
/// by default): the mailboxes that are on, the mail that waits for a reply (sender, subject and
/// time; Life OS never reads message text) and the drafts Claude wrote that are not sent yet.
/// The user's own drafts stay on the device.
public struct MailShare: Equatable, Sendable {
    /// Mailboxes that are on.
    public var accounts: [MailAccount]
    /// The mailbox new mail goes out from (Settings → Mail).
    public var defaultAccountID: UUID?
    /// Waiting mail of those mailboxes as Home shows it (set-aside mail left out).
    public var waiting: [MailWaitingMessage]
    /// Claude's drafts.
    public var drafts: [MailDraft]

    public init(accounts: [MailAccount], settings: MailPreferences, waiting: [MailWaitingMessage], drafts: [MailDraft]) {
        let enabled = accounts.filter(\.isEnabled)
        let ids = Set(enabled.map(\.id))
        self.accounts = enabled
        defaultAccountID = settings.sendingAccount(in: enabled)?.id
        self.waiting = waiting.filter { ids.contains($0.accountID) }
        self.drafts = drafts.filter { $0.author == .claude }
    }
}

public extension MailAddress {
    /// One address as Claude writes it: "anna@example.org" or "Anna Example <anna@example.org>",
    /// the name optionally in quotes. Same rules as `parseRecipient` in backend/src/mcp/mail.ts.
    static func recipient(_ text: String) -> MailAddress? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var name = ""
        var email = trimmed
        if trimmed.hasSuffix(">"), let open = trimmed.lastIndex(of: "<") {
            email = String(trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            name = String(trimmed[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
            if name.count >= 2, name.hasPrefix("\""), name.hasSuffix("\"") {
                name = String(name.dropFirst().dropLast())
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\\\", with: "\\")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard MailComposer.isSendableAddress(email), !EmailDraftRequest.hasControlCharacters(name),
              !name.contains("<"), !name.contains(">") else { return nil }
        return MailAddress(name: name, email: email)
    }
}

/// `draft_email`: an email Claude writes for the user to check. Claude cannot send mail: the
/// user sends the draft from Life OS or opens it in their mail app.
public struct EmailDraftRequest: Equatable, Sendable {
    /// The waiting mail it answers (`MailWaitingMessage.id`).
    public var replyTo: String?
    public var to: [MailAddress]
    public var cc: [MailAddress]
    public var subject: String?
    public var body: String
    /// Address of the mailbox it goes out from.
    public var from: String?
    /// Claude's short word to the user about the draft.
    public var note: String?

    public static let maxBodyLength = 20_000
    public static let maxNoteLength = 300
    public static let maxRecipients = 20

    public init(replyTo: String? = nil, to: [MailAddress] = [], cc: [MailAddress] = [], subject: String? = nil, body: String,
                from: String? = nil, note: String? = nil) {
        self.replyTo = replyTo
        self.to = to
        self.cc = cc
        self.subject = subject
        self.body = body
        self.from = from
        self.note = note
    }

    static func hasControlCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }

    /// The draft as Life OS keeps it, checked against the mailboxes and the mail it answers.
    /// Same rules as `draftEmail` in backend/src/mcp/mail.ts.
    /// - Parameter original: the waiting mail `replyTo` names, if it still waits.
    public func draft(id: UUID, accounts: [MailAccount], original: MailWaitingMessage?, now: Date) throws -> MailDraft {
        let enabled = accounts.filter(\.isEnabled)
        guard !enabled.isEmpty else {
            throw ToolWriteError("Life OS has no mailbox that is on. Ask the user to add one under Settings → Mail.")
        }
        var accountID: UUID?
        if let from {
            guard let account = enabled.first(where: { $0.address.lowercased() == from.lowercased() }) else {
                throw ToolWriteError("No mailbox with the address \(from) is shared. Use one get_waiting_mail lists.")
            }
            accountID = account.id
        }
        var mail: OutgoingMail
        if let replyTo {
            guard let original, original.id == replyTo else {
                throw ToolWriteError("No mail with id \(replyTo) waits for a reply. Use an id get_waiting_mail lists.")
            }
            mail = MailReply.to(original, body: body)
            if !to.isEmpty { mail.to = to }
            if let subject { mail.subject = subject }
            if accountID == nil, enabled.contains(where: { $0.id == original.accountID }) { accountID = original.accountID }
        } else {
            mail = OutgoingMail(to: to, subject: subject ?? "", body: body)
        }
        mail.cc = cc.filter { copy in !mail.to.contains { $0.email.lowercased() == copy.email.lowercased() } }
        return MailDraft(id: id, accountID: accountID, mail: mail, replyingTo: replyTo, author: .claude, note: note,
                         createdAt: now, updatedAt: now)
    }
}

public extension MailDraft {
    /// Claude wrote it and the user has not changed it since: a newer draft of Claude's for the
    /// same mail may replace it.
    var isUntouchedClaudeDraft: Bool { author == .claude && updatedAt == createdAt }
}
