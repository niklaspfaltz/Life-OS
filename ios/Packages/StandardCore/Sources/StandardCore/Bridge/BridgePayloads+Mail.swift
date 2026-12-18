import Foundation

/// Mirror records of mail (docs/BRIDGE.md), only with Claude's Mail access: `mail_mailbox`,
/// `mail_waiting` (sender, subject and time, never message text) and `mail_draft` (Claude's
/// drafts). Claude reads them with `get_waiting_mail`.
public extension BridgePayloadBuilder {
    func mailRecords(_ share: MailShare) -> [BridgeRecord] {
        let addresses = Dictionary(share.accounts.map { ($0.id, $0.address) }, uniquingKeysWith: { first, _ in first })
        let defaultAddress = share.defaultAccountID.flatMap { addresses[$0] }
        var records = share.accounts.map { mailbox($0, isDefault: $0.id == share.defaultAccountID) }
        records += share.waiting.compactMap { message in addresses[message.accountID].map { waitingMail(message, mailbox: $0) } }
        records += share.drafts.map { draft in
            mailDraft(draft, mailbox: draft.accountID.flatMap { addresses[$0] } ?? defaultAddress)
        }
        return records
    }

    func mailbox(_ account: MailAccount, isDefault: Bool) -> BridgeRecord {
        var p = Fields()
        p["address"] = .string(account.address)
        p["name"] = account.label.lowercased() == account.address.lowercased() ? nil : nonEmpty(account.label)
        p["isDefault"] = .bool(isDefault)
        return BridgeRecord(module: .mail, kind: .mailMailbox, id: account.id.uuidString, updatedAt: account.addedAt, payload: p.value)
    }

    func waitingMail(_ message: MailWaitingMessage, mailbox: String) -> BridgeRecord {
        var p = Fields()
        p["from"] = address(message.from)
        p["replyAddress"] = message.replyTo.map(address)
        p["subject"] = .string(message.subject)
        p["receivedAt"] = date(message.received)
        p["mailbox"] = .string(mailbox)
        p["unread"] = .bool(message.isUnread)
        p["direct"] = .bool(message.isDirect)
        return BridgeRecord(module: .mail, kind: .mailWaiting, id: message.id, updatedAt: message.received, payload: p.value)
    }

    func mailDraft(_ draft: MailDraft, mailbox: String?) -> BridgeRecord {
        var p = Fields()
        p["mailbox"] = mailbox.map(JSONValue.string)
        p["to"] = .array(draft.mail.to.map(address))
        p["cc"] = .array(draft.mail.cc.map(address))
        p["subject"] = .string(draft.mail.subject)
        p["body"] = .string(draft.mail.body)
        p["replyTo"] = draft.replyingTo.map(JSONValue.string)
        p["note"] = nonEmpty(draft.note)
        p["createdAt"] = date(draft.createdAt)
        p["updatedAt"] = date(draft.updatedAt)
        return BridgeRecord(module: .mail, kind: .mailDraft, id: draft.id.uuidString, updatedAt: draft.updatedAt, payload: p.value)
    }

    private func address(_ address: MailAddress) -> JSONValue {
        var o = Fields()
        o["name"] = nonEmpty(address.name)
        o["email"] = .string(address.email)
        return o.value
    }
}
