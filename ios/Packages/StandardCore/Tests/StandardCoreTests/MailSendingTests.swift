import Foundation
import Testing
@testable import StandardCore

/// A server that answers from a script and records what the client wrote.
private final class ScriptedSMTP: SMTPTransport {
    var replies: [String]
    var written: [String] = []
    var tlsStartedAfter: Int?

    init(_ replies: [String]) { self.replies = replies }

    func write(_ data: Data) async throws { written.append(String(decoding: data, as: UTF8.self)) }

    func readLine() async throws -> String {
        guard !replies.isEmpty else { throw SMTPError.connectionClosed }
        return replies.removeFirst()
    }

    func startTLS() async throws { tlsStartedAfter = written.count }

    var commands: [String] { written.map { $0.replacingOccurrences(of: "\r\n", with: "") } }
}

/// Quoted-printable back to text: soft breaks joined, =XX decoded.
private func decodeQP(_ text: String) -> String {
    let joined = text.replacingOccurrences(of: "=\r\n", with: "")
    return String(decoding: MailHeaders.quotedPrintable(joined), as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
}

@Suite struct MailSendingTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func spamAndAdvertisingStayOff() {
        let own: Set<String> = ["me@example.org"]
        func verdict(_ extra: String) -> NeedsReply.Reason? {
            let headers = MailHeaders(Data("From: Anna <anna@example.org>\r\nTo: me@example.org\r\nSubject: Hi\r\n\(extra)".utf8))
            return NeedsReply.assess(headers: headers, flags: [], received: now.addingTimeInterval(-600), ownAddresses: own, now: now)
        }
        #expect(verdict("X-Spam-Flag: YES\r\n") == .spam)
        #expect(verdict("X-Spam-Status: Yes, score=7.1 required=5.0\r\n") == .spam)
        #expect(verdict("X-Spam-Status: No, score=0.3 required=5.0\r\n") == nil)
        #expect(verdict("X-Spam: Yes\r\n") == .spam)
        #expect(verdict("X-Spamd-Result: default: True [12.40 / 15.00]\r\n") == .spam)
        #expect(verdict("X-Spamd-Result: default: False [0.10 / 15.00]\r\n") == nil)
        #expect(verdict("X-UI-Filterresults: junk:10;V03:K0:abc\r\n") == .spam)
        #expect(verdict("X-UI-Filterresults: notjunk:1;V03:K0:abc\r\n") == nil)
        #expect(verdict("X-MS-Exchange-Organization-SCL: 6\r\n") == .spam)
        #expect(verdict("X-MS-Exchange-Organization-SCL: 1\r\n") == nil)
        #expect(verdict("X-Forefront-Antispam-Report: CIP:192.0.2.1;CTRY:US;SFV:SPM;CAT:SPM;\r\n") == .spam)
        #expect(verdict("X-Forefront-Antispam-Report: CIP:192.0.2.1;SCL:1;SFV:NSPM;CAT:NONE;\r\n") == nil)
        #expect(verdict("X-Forefront-Antispam-Report: CIP:192.0.2.1;SCL:1;SFV:NSPM;CAT:BULK;\r\n") == .bulk)
        #expect(verdict("X-Microsoft-Antispam: BCL:7;ARA:1234\r\n") == .bulk)
        #expect(verdict("X-Microsoft-Antispam: BCL:0;\r\n") == nil)
        #expect(verdict("X-CSA-Complaints: csa-complaints@eco.de\r\n") == .bulk)
        #expect(verdict("X-Mailer: MailChimp Mailer - **CID123**\r\n") == .bulk)
        #expect(verdict("X-Mailer: Apple Mail (2.3654)\r\n") == nil)
        #expect(verdict("X-MC-User: abc123\r\n") == .bulk)
    }

    @Test func gmailLeavesOutPromotionsAndSocial() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 9))!
        #expect(IMAP.searchUnanswered(tag: "a3", since: day, calendar: calendar, gmailCategories: true)
                == "a3 UID SEARCH UNANSWERED UNDELETED UNDRAFT SINCE 1-Dec-2026 X-GM-RAW \"-category:promotions -category:social\"")
        let gmail = MailAccount(providerID: "gmail", address: "me@gmail.com", host: "imap.gmail.com", username: "me@gmail.com", auth: .password)
        let gmx = MailAccount(providerID: "gmx", address: "me@gmx.de", host: "imap.gmx.net", username: "me@gmx.de", auth: .password)
        #expect(gmail.isGmail && !gmx.isGmail)
        #expect(IMAP.fetchHeaders(tag: "a4", uids: [1]).contains("X-SPAM-FLAG"))
    }

    @Test func waitingMailKeepsWhatAReplyNeeds() throws {
        let account = MailAccount(providerID: "gmx", address: "me@example.org", host: "imap.gmx.net", username: "me@example.org", auth: .password)
        func fetched(_ uid: UInt32, _ extra: String) -> IMAPFetchedMessage {
            IMAPFetchedMessage(uid: uid, flags: [], internalDate: now.addingTimeInterval(-60),
                               header: Data("From: Anna <anna@example.org>\r\nTo: me@example.org\r\nSubject: Plan\r\nMessage-ID: <m\(uid)@x>\r\n\(extra)".utf8))
        }
        let result = NeedsReply.waiting([fetched(1, "Reply-To: Team <team@example.org>\r\nReferences: <a@x> <b@x>\r\n"),
                                         fetched(2, "Reply-To: anna@example.org\r\nIn-Reply-To: <c@x>\r\n")],
                                        account: account, now: now)
        let first = try #require(result.first { $0.uid == 1 })
        let second = try #require(result.first { $0.uid == 2 })
        #expect(first.replyTo == MailAddress(name: "Team", email: "team@example.org"))
        #expect(first.references == ["a@x", "b@x"])
        #expect(second.replyTo == nil, "Reply-To that is the sender adds nothing")
        #expect(second.references == ["c@x"])
        #expect(MailHeaders.messageIDs("<a@x>  <b@x> <a@x>") == ["a@x", "b@x"])

        let reply = MailReply.to(first)
        #expect(reply.to == [MailAddress(name: "Team", email: "team@example.org")])
        #expect(reply.subject == "Re: Plan")
        #expect(reply.inReplyTo == "m1@x")
        #expect(reply.references == ["a@x", "b@x", "m1@x"])
        #expect(MailReply.to(second).to == [MailAddress(name: "Anna", email: "anna@example.org")])
        #expect(MailReply.subject("RE: Plan") == "RE: Plan")
        #expect(MailReply.subject("AW: Termin") == "AW: Termin")
        #expect(MailReply.subject("(No subject)") == "Re:")
        let long = MailWaitingMessage(accountID: account.id, uid: 9, from: MailAddress(name: "", email: "a@x.org"), subject: "S",
                                      received: now, isUnread: true, isDirect: true, messageID: "p@x",
                                      references: (1...20).map { "r\($0)@x" })
        #expect(MailReply.to(long).references.count == MailReply.maxReferences)
        #expect(MailReply.to(long).references.last == "p@x")
    }

    @Test func messagesAreWellFormedAndRoundTrip() throws {
        var mail = OutgoingMail(to: [MailAddress(name: "Jürgen Müller", email: "juergen@example.de"),
                                     MailAddress(name: "Doe, Jane", email: "jane@example.org")],
                                cc: [MailAddress(name: "", email: "bob@example.org")],
                                subject: "Grüße zum Wochenende 🌲", body: "Hallo Jürgen,\n.punkt am Anfang\nPreis = 100% \n" + String(repeating: "ä", count: 60),
                                inReplyTo: "m1@x", references: ["a@x", "m1@x"])
        let data = MailComposer.message(mail, from: MailAddress(name: "Me", email: "me@example.org"), messageID: "id1@example.org",
                                        date: now, timeZone: TimeZone(identifier: "Europe/Berlin")!)
        let text = String(decoding: data, as: UTF8.self)
        let parts = text.components(separatedBy: "\r\n\r\n")
        let head = try #require(parts.first)
        let headers = MailHeaders(Data(head.utf8))
        #expect(headers.subject == mail.subject)
        #expect(headers.from == MailAddress(name: "Me", email: "me@example.org"))
        #expect(headers.to == mail.to)
        #expect(headers.cc.map(\.email) == ["bob@example.org"])
        #expect(headers.messageID == "id1@example.org")
        #expect(headers.inReplyTo == "m1@x")
        #expect(headers.references == ["a@x", "m1@x"])
        #expect(headers.value("date") == "Fri, 15 Jan 2027 09:00:00 +0100")
        #expect(headers.value("content-transfer-encoding") == "quoted-printable")
        #expect(head.split(separator: "\r\n").allSatisfy { $0.count <= 78 })
        #expect(!text.replacingOccurrences(of: "\r\n", with: "").contains { $0 == "\n" || $0 == "\r" }, "Only CRLF line ends")
        let body = parts.dropFirst().joined(separator: "\r\n\r\n")
        #expect(body.split(separator: "\r\n").allSatisfy { $0.count <= 76 })
        #expect(body.contains("Preis =3D 100%=20"), "= and a trailing space are encoded")
        #expect(decodeQP(body) == mail.body + "\n")

        mail.subject = "Line\r\nBcc: evil@example.org"
        let injected = String(decoding: MailComposer.message(mail, from: MailAddress(name: "Me", email: "me@example.org"),
                                                             messageID: "id2@example.org", date: now), as: UTF8.self)
        #expect(!injected.contains("\r\nBcc:"), "A line break cannot add a header")
        #expect(MailComposer.format(MailAddress(name: "A \"B\" C", email: "a@x.org")) == #""A \"B\" C" <a@x.org>"#)
        #expect(MailComposer.newMessageID(for: "me@Example.org", id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
                == "00000000-0000-0000-0000-000000000001@example.org")
    }

    @Test func outgoingMailSaysWhatIsMissing() {
        var mail = OutgoingMail(subject: "Hi", body: "Text")
        #expect(mail.problem() == "Add who it goes to.")
        mail.to = [MailAddress(name: "", email: "not an address")]
        #expect(mail.problem()?.contains("not an address") == true)
        mail.to = [MailAddress(name: "", email: "anna@example.org")]
        #expect(mail.problem() == nil)
        mail.cc = [MailAddress(name: "", email: "mü@example.org")]
        #expect(mail.problem() != nil, "SMTP without extensions takes ASCII addresses only")
    }

    @Test func smtpSignsInOverTLSAndSendsOnce() async throws {
        let server = ScriptedSMTP(["220 smtp.example.org ESMTP", "250-smtp.example.org", "250-AUTH LOGIN PLAIN", "250 SIZE 35000000",
                                   "235 2.7.0 Accepted", "250 2.1.0 OK", "250 2.1.5 OK", "251 2.1.5 forwarded", "354 Go ahead",
                                   "250 2.0.0 queued", "221 bye"])
        let message = Data("Subject: x\r\n\r\n.hidden\r\nline\r\n".utf8)
        try await SMTPClient(transport: server).send(message, from: "me@example.org", to: ["a@x.org", "b@x.org"],
                                                     auth: .password(username: "me@example.org", password: "pw"), security: .tls)
        let commands = server.commands
        #expect(commands.first == "EHLO [127.0.0.1]")
        let plain = try #require(commands.first { $0.hasPrefix("AUTH PLAIN ") })
        #expect(Data(base64Encoded: String(plain.dropFirst(11))) == Data("\0me@example.org\0pw".utf8))
        #expect(commands.contains("MAIL FROM:<me@example.org>") && commands.contains("RCPT TO:<a@x.org>") && commands.contains("RCPT TO:<b@x.org>"))
        #expect(server.written.contains("Subject: x\r\n\r\n..hidden\r\nline\r\n.\r\n"), "Dot-stuffed, ended with a lone dot")
        #expect(commands.last == "QUIT")
        #expect(server.tlsStartedAfter == nil)
    }

    @Test func smtpUpgradesWithStartTLSBeforeSigningIn() async throws {
        let server = ScriptedSMTP(["220 ready", "250-mail.example.org", "250-STARTTLS", "250 8BITMIME", "220 2.0.0 Ready to start TLS",
                                   "250-mail.example.org", "250 AUTH=LOGIN", "334 VXNlcm5hbWU6", "334 UGFzc3dvcmQ6", "235 ok",
                                   "250 ok", "250 ok", "354 go", "250 ok", "221 bye"])
        try await SMTPClient(transport: server).send(Data("x\r\n".utf8), from: "me@example.org", to: ["a@x.org"],
                                                     auth: .password(username: "me", password: "pw"), security: .startTLS)
        #expect(server.commands.prefix(3) == ["EHLO [127.0.0.1]", "STARTTLS", "EHLO [127.0.0.1]"])
        #expect(server.tlsStartedAfter == 2, "TLS starts right after STARTTLS, before anything else is sent")
        #expect(server.commands.contains("AUTH LOGIN"))
        #expect(server.commands.contains(Data("pw".utf8).base64EncodedString()))
    }

    @Test func smtpNeverSignsInWithoutEncryption() async {
        let server = ScriptedSMTP(["220 ready", "250-mail.example.org", "250 AUTH PLAIN LOGIN"])
        await #expect(throws: SMTPError.noTLS) {
            try await SMTPClient(transport: server).send(Data("x".utf8), from: "me@example.org", to: ["a@x.org"],
                                                         auth: .password(username: "me", password: "pw"), security: .startTLS)
        }
        #expect(!server.commands.contains { $0.hasPrefix("AUTH") })
    }

    @Test func smtpReportsRefusalsAndSendsNothing() async {
        let refused = ScriptedSMTP(["220 ready", "250-x", "250 AUTH PLAIN", "235 ok", "250 ok", "550 5.1.1 No such user", "250 reset"])
        await #expect(throws: SMTPError.recipientRefused("ghost@x.org", "5.1.1 No such user")) {
            try await SMTPClient(transport: refused).send(Data("x".utf8), from: "me@example.org", to: ["ghost@x.org"],
                                                          auth: .password(username: "me", password: "pw"), security: .tls)
        }
        #expect(!refused.commands.contains("DATA"))

        let token = ScriptedSMTP(["220 ready", "250-x", "250 AUTH XOAUTH2", "334 eyJzdGF0dXMiOiI0MDEifQ==",
                                  "535 5.7.8 Username and Password not accepted"])
        await #expect(throws: SMTPError.signInFailed("5.7.8 Username and Password not accepted")) {
            try await SMTPClient(transport: token).send(Data("x".utf8), from: "me@example.org", to: ["a@x.org"],
                                                        auth: .xoauth2(username: "me@example.org", accessToken: "t"), security: .tls)
        }
        #expect(token.commands.last == "", "An empty line answers the error challenge")

        let garbled = ScriptedSMTP(["hello"])
        await #expect(throws: SMTPError.malformedReply) {
            try await SMTPClient(transport: garbled).send(Data("x".utf8), from: "me@example.org", to: ["a@x.org"],
                                                          auth: .password(username: "me", password: "pw"), security: .tls)
        }
        #expect(SMTPClient.dotStuffed(Data("..x".utf8)) == Data("...x\r\n".utf8))
    }

    @Test func draftsAndSentFoldersAreFound() throws {
        let gmail = try #require(try IMAPMailbox.parse(Array(#"* LIST (\HasNoChildren \Drafts) "/" "[Gmail]/Entw&APw-rfe""#.utf8)))
        #expect(gmail.name == "[Gmail]/Entw&APw-rfe" && gmail.attributes.contains("\\Drafts"))
        let inbox = try #require(try IMAPMailbox.parse(Array(#"* LIST (\HasChildren) "." INBOX"#.utf8)))
        #expect(inbox.name == "INBOX")
        #expect(try IMAPMailbox.parse(Array("* SEARCH 1 2".utf8)) == nil)
        let boxes = [inbox, gmail, IMAPMailbox(name: "INBOX.Sent", attributes: []),
                     IMAPMailbox(name: "Drafts", attributes: ["\\Noselect"])]
        #expect(IMAP.folder(.drafts, in: boxes) == "[Gmail]/Entw&APw-rfe")
        #expect(IMAP.folder(.sent, in: boxes) == "INBOX.Sent")
        #expect(IMAP.folder(.drafts, in: [IMAPMailbox(name: "Drafts", attributes: ["\\Noselect"])]) == nil)
        #expect(try IMAP.append(tag: "a5", mailbox: "[Gmail]/Entw&APw-rfe", flags: ["\\Draft", "\\Seen"], size: 120)
                == #"a5 APPEND "[Gmail]/Entw&APw-rfe" (\Draft \Seen) {120}"#)
        #expect(IMAP.markAnswered(tag: "a6", uid: 41) == #"a6 UID STORE 41 +FLAGS.SILENT (\Answered)"#)
        #expect(IMAP.list(tag: "a2") == #"a2 LIST "" "*""#)
    }

    @Test func outgoingServersFollowTheProvider() {
        func account(_ provider: String, host: String, smtp: SMTPServer? = nil) -> MailAccount {
            MailAccount(providerID: provider, address: "me@example.org", host: host, username: "me@example.org", auth: .password, smtp: smtp)
        }
        #expect(account("icloud", host: "imap.mail.me.com").outgoingServer == SMTPServer(host: "smtp.mail.me.com", port: 587, security: .startTLS))
        #expect(account("custom", host: "imap.example.org").outgoingServer == SMTPServer(host: "smtp.example.org", port: 465, security: .tls))
        #expect(account("custom", host: "mail.example.org").outgoingServer.host == "mail.example.org")
        let own = SMTPServer(host: "out.example.org", port: 587, security: .startTLS)
        #expect(account("custom", host: "imap.example.org", smtp: own).outgoingServer == own)
        #expect(account("gmail", host: "imap.gmail.com").serverKeepsSentCopy)
        #expect(!account("gmx", host: "imap.gmx.net").serverKeepsSentCopy)
        #expect(MailProvider.all.filter { $0.id != "custom" }.allSatisfy { $0.smtp != nil }, "Every preset knows its outgoing server")
        #expect(SMTPServer.security(forPort: 465) == .tls && SMTPServer.security(forPort: 587) == .startTLS)
    }
}

@Suite struct MailDraftTests {
    @Test func theSendingMailboxAndTheMailApp() throws {
        let gmail = MailAccount(providerID: "gmail", address: "me@gmail.com", host: "imap.gmail.com", username: "me@gmail.com", auth: .password)
        var work = MailAccount(providerID: "gmx", address: "me@gmx.de", host: "imap.gmx.net", username: "me@gmx.de", auth: .password)
        var preferences = MailPreferences()
        #expect(preferences.sendingAccount(in: [gmail, work])?.id == gmail.id, "The first mailbox until one is chosen")
        preferences.sendingAccountID = work.id
        #expect(preferences.sendingAccount(in: [gmail, work])?.id == work.id)
        work.isEnabled = false
        #expect(preferences.sendingAccount(in: [gmail, work])?.id == gmail.id, "A mailbox that is off does not send")
        #expect(preferences.sendingAccount(in: []) == nil)

        #expect(MailApp.automatic.resolved(for: gmail) == .gmail)
        #expect(MailApp.automatic.resolved(for: work) == .appleMail)
        #expect(MailApp.outlook.resolved(for: gmail) == .outlook)
        #expect(MailApp.appleMail.openURL.absoluteString == "message://")

        let mail = OutgoingMail(to: [MailAddress(name: "Anna", email: "anna@example.org"), MailAddress(name: "", email: "b+x@example.org")],
                                subject: "Grüße & mehr", body: "Zeile 1\nZeile 2 = gut")
        let mailto = try #require(MailApp.appleMail.composeURL(mail)).absoluteString
        #expect(mailto == "mailto:anna@example.org,b%2Bx@example.org?subject=Gr%C3%BC%C3%9Fe%20%26%20mehr&body=Zeile%201%0D%0AZeile%202%20%3D%20gut")
        #expect(try #require(MailApp.gmail.composeURL(mail)).absoluteString.hasPrefix("googlegmail:///co?to=anna@example.org,b%2Bx@example.org&subject="))

        let decoded = try JSONDecoder().decode(MailPreferences.self, from: Data(#"{"app":"somethingNew"}"#.utf8))
        #expect(decoded.recentCount == 4)
        let limited = try JSONDecoder().decode(MailPreferences.self, from: Data(#"{"recentCount":90}"#.utf8))
        #expect(limited.recentCount == 50)
        #expect(decoded == MailPreferences(), "Unknown values fall back instead of failing")
    }

    @Test func draftsHaveATitle() {
        let anna = MailAddress(name: "Anna", email: "anna@example.org")
        #expect(MailDraft(mail: OutgoingMail(to: [anna]), replyingTo: "x-1").title == "Reply to Anna")
        #expect(MailDraft(mail: OutgoingMail(to: [MailAddress(name: "", email: "b@x.org")])).title == "To b@x.org")
        #expect(MailDraft(mail: OutgoingMail()).title == "New message")
        let draft = MailDraft(mail: OutgoingMail(to: [anna]), author: .claude, note: "Short and friendly.")
        let copy = try? JSONDecoder().decode(MailDraft.self, from: JSONEncoder().encode(draft))
        #expect(copy == draft)
    }

    @Test func recipientsAreReadAsTyped() {
        let typed = RecipientField.parse(#"Anna Example <anna@example.org>, "Doe, Jane" <jane@example.org>; ben@example.org"#
            + "\nanna@EXAMPLE.org, anna, , bad@@x.org")
        #expect(typed.addresses == [MailAddress(name: "Anna Example", email: "anna@example.org"),
                                    MailAddress(name: "Doe, Jane", email: "jane@example.org"),
                                    MailAddress(name: "", email: "ben@example.org")], "Each address once, names kept")
        #expect(typed.unknown == ["anna", "bad@@x.org"], "What is not an address is named, not dropped")

        let text = RecipientField.text(typed.addresses)
        #expect(text == #"Anna Example <anna@example.org>, "Doe, Jane" <jane@example.org>, ben@example.org"#)
        #expect(RecipientField.parse(text).addresses == typed.addresses, "The field reads back what it shows")
        #expect(RecipientField.parse("  ").addresses.isEmpty)
        #expect(RecipientField.parse("Jörg <jörg@example.org>").unknown == ["Jörg <jörg@example.org>"], "Only addresses SMTP takes as they are")
    }

    @Test func aDraftWithoutAddressHasNoEmptyTo() {
        let data = MailComposer.message(OutgoingMail(subject: "Idea", body: "Later"), from: MailAddress(name: "", email: "me@example.org"),
                                        messageID: "1@example.org", date: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("\r\nTo:"))
        #expect(text.contains("\r\nSubject: Idea\r\n"))
    }
}
