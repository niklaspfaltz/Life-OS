import Foundation
import Testing
@testable import StandardCore

// These cases mirror backend/test/mail.test.ts: the server checks a draft first, the device again.

@Suite struct ClaudeMailTests {
    let gmx = MailAccount(id: UUID(uuidString: "A0000000-0000-0000-0000-00000000000A")!, providerID: "gmx", address: "me@gmx.de",
                          host: "imap.gmx.net", username: "me@gmx.de", auth: .password, addedAt: date(2026, 1, 5))
    let gmail = MailAccount(id: UUID(uuidString: "B0000000-0000-0000-0000-00000000000B")!, providerID: "gmail", address: "Me@Gmail.com",
                            label: "Private", host: "imap.gmail.com", username: "me@gmail.com", auth: .password, addedAt: date(2026, 2, 1))
    var anna: MailWaitingMessage {
        MailWaitingMessage(accountID: gmx.id, uid: 7, from: MailAddress(name: "Anna Example", email: "anna@example.org"),
                           subject: "Lunch on Friday?", received: date(2026, 6, 9, 8), isUnread: true, isDirect: true,
                           messageID: "m7@example.org", references: ["m1@example.org"])
    }
    var office: MailWaitingMessage {
        MailWaitingMessage(accountID: gmail.id, uid: 3, from: MailAddress(name: "", email: "office@example.com"), subject: "AW: Invoice",
                           received: date(2026, 6, 9, 9, 30), isUnread: false, isDirect: false, messageID: "m3@example.com",
                           replyTo: MailAddress(name: "Front desk", email: "desk@example.com"))
    }

    func parse(_ arguments: [String: JSONValue]) throws -> EmailDraftRequest {
        guard case .draftEmail(let request) = try ToolWriteParser.parse(toolName: "draft_email", arguments: arguments, calendar: testCalendar) else {
            throw ToolWriteError("not a draft")
        }
        return request
    }

    func failure(_ arguments: [String: JSONValue]) -> String? {
        do {
            _ = try parse(arguments)
            return nil
        } catch let error as ToolWriteError {
            return error.message
        } catch {
            return "\(error)"
        }
    }

    func failure(_ make: () throws -> MailDraft) -> String? {
        do {
            _ = try make()
            return nil
        } catch let error as ToolWriteError {
            return error.message
        } catch {
            return "\(error)"
        }
    }

    @Test func readsAddressesLikeTheServer() {
        #expect(MailAddress.recipient("anna@example.org") == MailAddress(name: "", email: "anna@example.org"))
        #expect(MailAddress.recipient("  Anna Example <anna@example.org> ") == MailAddress(name: "Anna Example", email: "anna@example.org"))
        #expect(MailAddress.recipient("\"Example, Anna\" <anna@example.org>") == MailAddress(name: "Example, Anna", email: "anna@example.org"))
        #expect(MailAddress.recipient("\"Say \\\"hi\\\"\" <a@b.co>") == MailAddress(name: "Say \"hi\"", email: "a@b.co"))
        #expect(MailAddress.recipient("<anna@example.org>") == MailAddress(name: "", email: "anna@example.org"))
        for wrong in ["anna", "anna@", "@x.org", "a@b", "a@.b.c", "a@b.c.", "a b@c.de", "jörg@example.org", "a@b@c.de",
                      "Anna anna@example.org", "Anna\n<anna@x.org>x", "An<na <a@b.co>", "Line\u{7} <a@b.co>"] {
            #expect(MailAddress.recipient(wrong) == nil, "\(wrong)")
        }
    }

    @Test func checksTheShapeOfADraft() throws {
        #expect(failure(["to": ["anna@example.org"], "subject": "Hi", "body": "Hello"]) == nil)
        #expect(failure(["replyTo": "x", "body": "Hello"]) == nil)
        #expect(failure(["subject": "Hi", "body": "Hello"]) == "to is required unless replyTo is set.")
        #expect(failure(["to": ["anna@example.org"], "body": "Hello"]) == "subject is required unless replyTo is set.")
        #expect(failure(["to": ["anna@example.org"], "subject": "Hi", "body": "  \n "]) == "body is required.")
        #expect(failure(["to": ["anna@example.org", "nope"], "subject": "Hi", "body": "x"]) == "to[1] is not an email address Life OS can send to.")
        #expect(failure(["to": ["anna@example.org"], "subject": "Hi\r\nBcc: x@y.z", "body": "x"]) == "subject must be one line.")

        let request = try parse(["to": ["Anna <anna@example.org>", "ANNA@example.org"], "cc": ["sam@example.org"], "subject": " Hi ",
                                 "body": "Hello\n", "from": " me@gmx.de ", "note": " Short. "])
        #expect(request == EmailDraftRequest(to: [MailAddress(name: "Anna", email: "anna@example.org")],
                                             cc: [MailAddress(name: "", email: "sam@example.org")], subject: "Hi", body: "Hello\n",
                                             from: "me@gmx.de", note: "Short."))
        let write = ToolWrite.draftEmail(request)
        #expect(write.summary(calendar: testCalendar) == "Draft an email to Anna: “Hi”")
        #expect(ToolWrite.draftEmail(try parse(["replyTo": "x", "body": "Hello"])).summary(calendar: testCalendar) == "Draft a reply")
    }

    @Test func answersFromTheMailboxTheMailCameTo() throws {
        let id = UUID()
        let now = date(2026, 6, 10, 12)
        let draft = try EmailDraftRequest(replyTo: anna.id, body: "Friday works.", note: "Short and friendly.")
            .draft(id: id, accounts: [gmx, gmail], original: anna, now: now)
        #expect(draft.id == id)
        #expect(draft.accountID == gmx.id)
        #expect(draft.author == .claude)
        #expect(draft.replyingTo == anna.id)
        #expect(draft.note == "Short and friendly.")
        #expect(draft.mail.to == [MailAddress(name: "Anna Example", email: "anna@example.org")])
        #expect(draft.mail.subject == "Re: Lunch on Friday?")
        #expect(draft.mail.inReplyTo == "m7@example.org")
        #expect(draft.mail.references == ["m1@example.org", "m7@example.org"])
        #expect(draft.createdAt == now && draft.updatedAt == now && draft.isUntouchedClaudeDraft)

        // Reply-To wins over the sender; a stacked prefix stays; Cc never repeats To.
        let second = try EmailDraftRequest(replyTo: office.id, cc: [MailAddress(name: "", email: "DESK@example.com"),
                                                                       MailAddress(name: "Boss", email: "boss@example.com")], body: "Paid.")
            .draft(id: UUID(), accounts: [gmx, gmail], original: office, now: now)
        #expect(second.accountID == gmail.id)
        #expect(second.mail.to == [MailAddress(name: "Front desk", email: "desk@example.com")])
        #expect(second.mail.cc == [MailAddress(name: "Boss", email: "boss@example.com")])
        #expect(second.mail.subject == "AW: Invoice")

        // An address and subject Claude gives replace the defaults.
        let third = try EmailDraftRequest(replyTo: anna.id, to: [MailAddress(name: "", email: "team@example.org")], subject: "Re: Lunch",
                                          body: "All of us?", from: "me@gmail.com")
            .draft(id: UUID(), accounts: [gmx, gmail], original: anna, now: now)
        #expect(third.accountID == gmail.id)
        #expect(third.mail.to.map(\.email) == ["team@example.org"])
        #expect(third.mail.subject == "Re: Lunch")
        #expect(third.mail.inReplyTo == "m7@example.org")
    }

    @Test func refusesWhatIsNotShared() {
        let now = date(2026, 6, 10, 12)
        let newMail = EmailDraftRequest(to: [MailAddress(name: "", email: "anna@example.org")], subject: "Hi", body: "x")
        #expect(failure { try newMail.draft(id: UUID(), accounts: [gmx, gmail], original: nil, now: now) } == nil)
        #expect((try? newMail.draft(id: UUID(), accounts: [gmx, gmail], original: nil, now: now))?.accountID == nil)
        var wrongFrom = newMail
        wrongFrom.from = "other@example.org"
        #expect(failure { try wrongFrom.draft(id: UUID(), accounts: [gmx, gmail], original: nil, now: now) }
            == "No mailbox with the address other@example.org is shared. Use one get_waiting_mail lists.")
        let reply = EmailDraftRequest(replyTo: "gone-1", body: "x")
        #expect(failure { try reply.draft(id: UUID(), accounts: [gmx], original: nil, now: now) }
            == "No mail with id gone-1 waits for a reply. Use an id get_waiting_mail lists.")
        var off = gmx
        off.isEnabled = false
        #expect(failure { try newMail.draft(id: UUID(), accounts: [off], original: nil, now: now) }?.contains("no mailbox that is on") == true)
        // A reply to mail of a mailbox that is off goes out from the default one.
        let fromDefault = try? EmailDraftRequest(replyTo: anna.id, body: "x").draft(id: UUID(), accounts: [off, gmail], original: anna, now: now)
        #expect(fromDefault != nil && fromDefault?.accountID == nil)
    }

    @Test func sharesOnlyWhatClaudeMaySee() throws {
        var off = gmx
        off.isEnabled = false
        let mine = MailDraft(mail: OutgoingMail(to: [MailAddress(name: "", email: "x@example.org")], subject: "Mine", body: "Private"))
        let claudes = MailDraft(id: UUID(uuidString: "D1000000-0000-0000-0000-000000000001")!, accountID: nil,
                                mail: MailReply.to(office, body: "Paid."), replyingTo: office.id, author: .claude, note: "Done",
                                createdAt: date(2026, 6, 9, 21), updatedAt: date(2026, 6, 9, 21))
        let share = MailShare(accounts: [off, gmail], settings: MailPreferences(sendingAccountID: off.id), waiting: [anna, office],
                              drafts: [mine, claudes])
        #expect(share.accounts.map(\.id) == [gmail.id])
        #expect(share.defaultAccountID == gmail.id)
        #expect(share.waiting.map(\.id) == [office.id])
        #expect(share.drafts.map(\.id) == [claudes.id])

        let records = BridgePayloadBuilder(calendar: testCalendar).mailRecords(share)
        #expect(records.map(\.kind) == [.mailMailbox, .mailWaiting, .mailDraft])
        #expect(records.allSatisfy { $0.module == .mail })
        #expect(records[0].payload == ["address": "Me@Gmail.com", "name": "Private", "isDefault": true])
        #expect(records[1].id == "B0000000-0000-0000-0000-00000000000B-3")
        #expect(records[1].payload["replyAddress"] == ["name": "Front desk", "email": "desk@example.com"])
        #expect(records[1].payload["receivedAt"] == "2026-06-09T09:30:00+02:00")
        #expect(records[1].payload["body"] == nil)
        #expect(records[2].payload["mailbox"] == "Me@Gmail.com")
        #expect(records[2].payload["to"] == [["name": "Front desk", "email": "desk@example.com"]])
        #expect(records[2].payload["note"] == "Done")

        // Claude reads them back as the server does.
        let reader = BridgeReader(calendar: testCalendar, now: date(2026, 6, 10, 12), records: records)
        let result = try reader.run("get_waiting_mail", arguments: [:])
        #expect(result["total"] == 1)
        #expect(result["messages"]?.arrayValue?.first?["draftId"] == .string(claudes.id.uuidString))
        let empty = BridgeReader(calendar: testCalendar, now: date(2026, 6, 10, 12), records: [])
        #expect(throws: BridgeReader.ReadError.self) { try empty.run("get_waiting_mail", arguments: [:]) }
    }

    @Test func mailIsOffUntilTheUserAllowsIt() throws {
        #expect(AIModule.mail.isSensitive)
        #expect(ClaudePermissions.default.level(for: .mail) == .off)
        // Settings saved before Mail existed keep it off.
        let old = try JSONDecoder().decode(ClaudePermissions.self, from: Data(#"{"modules":{"tasks":"readWrite"},"externalAccessEnabled":true}"#.utf8))
        #expect(old.level(for: .mail) == .off)
    }
}
