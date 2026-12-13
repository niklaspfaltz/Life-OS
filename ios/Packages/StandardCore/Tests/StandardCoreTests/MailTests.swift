import Foundation
import Testing
@testable import StandardCore

@Suite struct MailTests {
    func bytes(_ text: String) -> [UInt8] { Array(text.utf8) }

    @Test func commandsQuoteAndStayReadOnly() throws {
        #expect(try IMAP.login(tag: "a1", username: "me@example.org", password: #"pa"ss\word"#)
                == #"a1 LOGIN "me@example.org" "pa\"ss\\word""#)
        #expect(throws: IMAPError.invalidArgument) { try IMAP.login(tag: "a1", username: "me", password: "x\r\na2 DELETE INBOX") }
        #expect(IMAP.examineInbox(tag: "a2") == "a2 EXAMINE INBOX")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let day = calendar.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 9))!
        #expect(IMAP.searchUnanswered(tag: "a3", since: day, calendar: calendar) == "a3 UID SEARCH UNANSWERED UNDELETED UNDRAFT SINCE 24-Nov-2026")
        let fetch = IMAP.fetchHeaders(tag: "a4", uids: [7, 9])
        #expect(fetch.hasPrefix("a4 UID FETCH 7,9 (UID FLAGS INTERNALDATE BODY.PEEK[HEADER.FIELDS (FROM TO"))
        #expect(fetch.contains("BODY.PEEK"), "PEEK keeps messages unread")
        let decoded = String(decoding: Data(base64Encoded: OAuth.xoauth2(user: "me@example.org", accessToken: "tok"))!, as: UTF8.self)
        #expect(decoded == "user=me@example.org\u{01}auth=Bearer tok\u{01}\u{01}")
    }

    @Test func readerWaitsForLiteralsAndSplitsResponses() throws {
        var reader = IMAPResponseReader()
        let header = "From: Anna <anna@example.org>\r\nSubject: Hi\r\n\r\n"
        let first = "* 3 FETCH (UID 41 FLAGS (\\Seen) INTERNALDATE \" 1-Dec-2026 10:00:00 +0100\" BODY[HEADER.FIELDS (FROM SUBJECT)] {\(header.utf8.count)}\r\n"
        try reader.append(bytes("* OK [CAPABILITY IMAP4rev1] ready\r\n" + first))
        #expect(try reader.next().map { String(decoding: $0, as: UTF8.self) } == "* OK [CAPABILITY IMAP4rev1] ready")
        #expect(try reader.next() == nil, "The literal has not arrived yet")
        try reader.append(bytes(header + ")\r\na4 OK done\r\n"))
        let response = try #require(try reader.next())
        let message = try #require(try IMAPFetchedMessage.parse(response))
        #expect(message.uid == 41 && message.flags == ["\\Seen"])
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        #expect(message.internalDate == berlin.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10)))
        #expect(String(decoding: message.header, as: UTF8.self) == header)
        let done = try #require(try reader.next())
        let status = try #require(IMAPStatusLine(done))
        #expect(status.tag == "a4" && status.status == .ok)
        #expect(IMAPFetchedMessage.searchResult(bytes("* SEARCH 4 7 19")) == [4, 7, 19])
        #expect(IMAPFetchedMessage.searchResult(bytes("* SEARCH")) == [])
        #expect(IMAPStatusLine(bytes("a1 NO [AUTHENTICATIONFAILED] Invalid credentials"))?.message == "Invalid credentials")
    }

    @Test func headersAreUnfoldedAndDecoded() {
        let raw = """
        From: =?UTF-8?Q?J=C3=BCrgen_M=C3=BCller?= <juergen@example.de>\r
        To: "Doe, Jane" <jane@example.org>, bob@example.org\r
        Subject: =?UTF-8?B?w5xiZXJ3ZWlzdW5n?=\r
         =?ISO-8859-1?Q?_f=FCr_M=E4rz?=\r
        Message-ID: <abc@mail.example.de>\r
        \r

        """
        let headers = MailHeaders(Data(raw.utf8))
        #expect(headers.from == MailAddress(name: "Jürgen Müller", email: "juergen@example.de"))
        #expect(headers.subject == "Überweisung für März")
        #expect(headers.to.map(\.email) == ["jane@example.org", "bob@example.org"])
        #expect(headers.to.first?.name == "Doe, Jane")
        #expect(headers.messageID == "abc@mail.example.de")
        #expect(MailHeaders.decodeWords("Re: =?utf-8?q?Caf=C3=A9?= ok") == "Re: Café ok")
        #expect(MailHeaders.decodeWords("=?broken") == "=?broken")
    }

    @Test func onlyMailFromPeopleThatWaitsIsKept() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let own: Set<String> = ["me@example.org"]
        func verdict(_ extra: String, from: String = "Anna <anna@example.org>", flags: [String] = [], age: TimeInterval = 3_600) -> NeedsReply.Reason? {
            let headers = MailHeaders(Data("From: \(from)\r\nTo: me@example.org\r\nSubject: Hi\r\n\(extra)".utf8))
            return NeedsReply.assess(headers: headers, flags: flags, received: now.addingTimeInterval(-age), ownAddresses: own, now: now)
        }
        #expect(verdict("") == nil)
        #expect(verdict("", flags: ["\\Seen"]) == nil, "Read but unanswered still waits")
        #expect(verdict("", flags: ["\\Answered"]) == .answered)
        #expect(verdict("", age: 15 * 86_400) == .tooOld)
        #expect(verdict("", from: "Me <ME@example.org>") == .fromYou)
        #expect(verdict("List-Unsubscribe: <https://x.org/u>\r\n") == .mailingList)
        #expect(verdict("List-Id: team.lists.example.org\r\n") == .mailingList)
        #expect(verdict("Auto-Submitted: auto-replied\r\n") == .automated)
        #expect(verdict("Auto-Submitted: no\r\n") == nil)
        #expect(verdict("Precedence: bulk\r\n") == .automated)
        #expect(verdict("X-Auto-Response-Suppress: All\r\n") == .automated)
        #expect(verdict("", from: "Shop <no-reply@shop.example>") == .noReplySender)
        #expect(verdict("", from: "notifications+abc@github.example") == .noReplySender)
        #expect(verdict("", flags: ["$Junk"]) == .junk)
    }

    @Test func waitingMessagesPutDirectAndNewFirst() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let account = MailAccount(providerID: "gmx", address: "me@example.org", host: "imap.gmx.net", username: "me@example.org", auth: .password)
        func message(_ uid: UInt32, to: String, age: TimeInterval, extra: String = "") -> IMAPFetchedMessage {
            IMAPFetchedMessage(uid: uid, flags: [], internalDate: now.addingTimeInterval(-age),
                               header: Data("From: P\(uid) <p\(uid)@example.org>\r\nTo: \(to)\r\nSubject: S\(uid)\r\nMessage-ID: <m\(uid)@x>\r\n\(extra)".utf8))
        }
        let result = NeedsReply.waiting([message(1, to: "team@example.org", age: 60),
                                         message(2, to: "me@example.org", age: 7_200),
                                         message(3, to: "me@example.org", age: 600),
                                         message(4, to: "me@example.org", age: 60, extra: "Precedence: list\r\n")],
                                        account: account, now: now)
        #expect(result.map(\.uid) == [3, 2, 1])
        #expect(result.first?.isUnread == true && result.last?.isDirect == false)
        #expect(result.first?.mailAppURL?.absoluteString == "message://%3Cm3@x%3E")
        #expect(NeedsReply.uidsToFetch(Array(1...80)).count == NeedsReply.maxMessages)
        #expect(NeedsReply.uidsToFetch(Array(1...80)).first == 31)
    }

    @Test func providersAddressesAndHosts() {
        #expect(MailProvider.provider(forAddress: "Jane@GMX.de")?.id == "gmx")
        #expect(MailProvider.provider(forAddress: "jane@web.de")?.host == "imap.web.de")
        #expect(MailProvider.provider(forAddress: "jane@company.example") == nil)
        #expect(MailProvider.provider(forAddress: "jane@bluewin.ch")?.host == "imaps.bluewin.ch")
        #expect(MailProvider.provider(forAddress: "jane@sunrise.ch")?.host == "imap.sunrise.ch")
        #expect(MailProvider.provider(forAddress: "jane@freenet.de")?.host == "mx.freenet.de")
        #expect(MailProvider.provider(forAddress: "jane@mail.de")?.host == "imap.mail.de")
        let domains = MailProvider.all.flatMap(\.domains)
        #expect(Set(domains).count == domains.count, "a domain picks one provider")
        #expect(MailProvider.all.last?.id == "custom")
        #expect(Set(MailProvider.all.map(\.id)).count == MailProvider.all.count)
        for provider in MailProvider.all {
            #expect(!provider.steps.isEmpty && provider.port == 993, "\(provider.name)")
            #expect(provider.id == "custom" || MailProvider.isValidHost(provider.host), "\(provider.name)")
        }
        let offered = MailProvider.available(configured: []).map(\.id)
        #expect(!offered.contains("outlook"), "OAuth-only providers are hidden without a client ID")
        #expect(offered.contains("gmail") && offered.contains("icloud") && offered.contains("custom"))
        #expect(MailProvider.available(configured: [.microsoft]).contains { $0.id == "outlook" })
        #expect(MailProvider.isValidAddress("a@b.de") && !MailProvider.isValidAddress("a@b") && !MailProvider.isValidAddress("a b@c.de"))
        #expect(MailProvider.isValidHost("imap.example.org") && !MailProvider.isValidHost("https://x.org") && !MailProvider.isValidHost("x"))
        var account = MailAccount(providerID: "gmail", address: "Me@Gmail.com", host: "imap.gmail.com", username: "me@gmail.com",
                                  auth: .password, aliases: ["alias@example.org"])
        #expect(account.ownAddresses == ["me@gmail.com", "alias@example.org"])
        #expect(account.needsCheck(now: Date()))
        account.lastCheck = Date()
        #expect(!account.needsCheck(now: Date().addingTimeInterval(60)))
    }

    @Test func oauthNeedsAConfiguredClientAndChecksState() throws {
        #expect(OAuthConfiguration.make(.google, clientID: "", bundleID: "com.example.standard") == nil)
        #expect(OAuthConfiguration.make(.google, clientID: "$(STANDARD_GOOGLE_CLIENT_ID)", bundleID: "x") == nil)
        let google = try #require(OAuthConfiguration.make(.google, clientID: "123-abc.apps.googleusercontent.com", bundleID: "x"))
        #expect(google.redirectURI == "com.googleusercontent.apps.123-abc:/oauth2redirect")
        #expect(google.callbackScheme == "com.googleusercontent.apps.123-abc")
        let microsoft = try #require(OAuthConfiguration.make(.microsoft, clientID: "guid", bundleID: "com.example.standard"))
        #expect(microsoft.redirectURI == "msauth.com.example.standard://auth")

        // RFC 7636 appendix B verifier; the challenge is its SHA-256, base64url.
        let pkce = PKCE(random: [116, 24, 223, 180, 151, 153, 224, 37, 79, 250, 96, 125, 216, 173, 187, 186, 22, 212, 37, 77, 105, 214,
                                 191, 240, 91, 88, 5, 88, 83, 132, 141, 121])
        #expect(pkce.verifier == "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")

        let url = google.authorizationURL(state: "s1", pkce: pkce, loginHint: "me@gmail.com")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(URLQueryItem(name: "code_challenge_method", value: "S256")))
        #expect(items.contains(URLQueryItem(name: "scope", value: "https://mail.google.com/")))
        #expect(!url.absoluteString.contains("secret"))
        #expect(try google.code(from: URL(string: "com.googleusercontent.apps.123-abc:/oauth2redirect?state=s1&code=c0de")!, state: "s1") == "c0de")
        #expect(throws: OAuthError.stateMismatch) {
            try google.code(from: URL(string: "x:/r?state=other&code=c0de")!, state: "s1")
        }
        let body = String(decoding: google.tokenRequestBody(code: "a/b", verifier: "v"), as: UTF8.self)
        #expect(body.contains("code=a%2Fb") && body.contains("code_verifier=v") && body.contains("grant_type=authorization_code"))

        let now = Date(timeIntervalSince1970: 1_000)
        let tokens = try OAuthTokens.parse(Data(#"{"access_token":"A","refresh_token":"R","expires_in":3600}"#.utf8), now: now)
        #expect(tokens.refreshToken == "R" && tokens.isValid(now: now) && !tokens.isValid(now: now.addingTimeInterval(3_590)))
        let refreshed = try OAuthTokens.parse(Data(#"{"access_token":"B","expires_in":3600}"#.utf8), now: now, previous: tokens)
        #expect(refreshed.refreshToken == "R")
        #expect(throws: OAuthError.signInExpired) { try OAuthTokens.parse(Data(#"{"error":"invalid_grant"}"#.utf8), now: now) }
    }
}
