import Foundation
import XCTest
import StandardCore
import StandardData
import StandardIntegrations

/// Mailboxes on the device: a mailbox is kept only after a successful sign-in, its password
/// goes to the secret store only, waiting mail is filtered and can be set aside, OAuth runs
/// with PKCE and refreshes its token, and removing forgets everything.
final class MailStoreTests: XCTestCase {
    private var suiteName: String!
    private var directory: URL!

    override func setUp() {
        suiteName = "standard.tests.mail.\(UUID().uuidString)"
        directory = FileManager.default.temporaryDirectory.appending(path: "mail-\(UUID().uuidString)")
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
    }

    private final class MemorySecrets: SecretStore, @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String: Data] = [:]
        func data(for key: String) -> Data? { lock.withLock { values[key] } }
        func set(_ data: Data?, for key: String) { lock.withLock { values[key] = data } }
        var all: [String: Data] { lock.withLock { values } }
    }

    private final class StubReader: MailboxReading, @unchecked Sendable {
        private let lock = NSLock()
        var acceptedPassword = "right"
        var acceptedToken = "access-1"
        var messages: [IMAPFetchedMessage] = []
        private(set) var credentials: [String] = []

        func recentUnanswered(account: MailAccount, credential: MailCredential, since: Date, calendar: Calendar) async throws -> [IMAPFetchedMessage] {
            try lock.withLock {
                switch credential {
                case .password(let password):
                    credentials.append("password:\(password)")
                    guard password == acceptedPassword else { throw IMAPError.signInFailed("Invalid credentials") }
                case .accessToken(let token):
                    credentials.append("token:\(token)")
                    guard token == acceptedToken else { throw IMAPError.signInFailed("Invalid token") }
                }
                return messages
            }
        }
    }

    private final class StubSender: MailSending, @unchecked Sendable {
        private let lock = NSLock()
        var failure: Error?
        private(set) var sent: [(message: String, from: String, to: [String])] = []
        private(set) var filed: [(role: IMAP.FolderRole, message: String, mailbox: String)] = []
        private(set) var answered: [UInt32] = []

        func send(_ message: Data, from sender: String, to recipients: [String], account: MailAccount,
                  credential: MailCredential) async throws {
            try lock.withLock {
                if let failure { throw failure }
                sent.append((String(decoding: message, as: UTF8.self), sender, recipients))
            }
        }

        func file(_ message: Data, as role: IMAP.FolderRole, account: MailAccount, credential: MailCredential) async throws {
            lock.withLock { filed.append((role, String(decoding: message, as: UTF8.self), account.address)) }
        }

        func markAnswered(uid: UInt32, account: MailAccount, credential: MailCredential) async throws {
            lock.withLock { answered.append(uid) }
        }
    }

    @MainActor
    private final class StubAuthorizer: OAuthAuthorizing {
        var requested: URL?
        func authorize(url: URL, callbackScheme: String) async throws -> URL {
            requested = url
            let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
            return URL(string: "\(callbackScheme)://auth?code=the-code&state=\(state)")!
        }
    }

    private final class StubExchanger: OAuthTokenExchanging, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var forms: [String] = []
        var answers: [String] = []
        func post(_ url: URL, form: Data) async throws -> Data {
            lock.withLock {
                forms.append(String(decoding: form, as: UTF8.self))
                return Data(answers.removeFirst().utf8)
            }
        }
    }

    private let now = Date()

    private func message(_ uid: UInt32, from: String, extra: String = "") -> IMAPFetchedMessage {
        IMAPFetchedMessage(uid: uid, flags: [], internalDate: now.addingTimeInterval(-3_600),
                           header: Data("From: \(from)\r\nTo: me@gmx.de\r\nSubject: Question \(uid)\r\nMessage-ID: <m\(uid)@x>\r\n\(extra)".utf8))
    }

    @MainActor
    private func makeStore(_ reader: StubReader, secrets: MemorySecrets, sender: StubSender? = nil, authorizer: StubAuthorizer? = nil,
                           exchanger: StubExchanger = StubExchanger(), oauth: [OAuthConfiguration] = []) throws -> (MailStore, PreferencesStore) {
        let preferences = PreferencesStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
        let store = MailStore(preferences: preferences, secrets: secrets, directory: directory, reader: reader, sender: sender,
                              authorizer: authorizer, exchanger: exchanger, oauth: oauth)
        return (store, preferences)
    }

    @MainActor
    func testAMailboxIsKeptOnlyAfterSigningIn() async throws {
        let reader = StubReader()
        reader.messages = [message(1, from: "Anna <anna@example.org>"),
                           message(2, from: "Shop <noreply@shop.example>"),
                           message(3, from: "News <news@example.org>", extra: "List-Unsubscribe: <https://x>\r\n")]
        let secrets = MemorySecrets()
        let (store, preferences) = try makeStore(reader, secrets: secrets)
        let gmx = try XCTUnwrap(MailProvider.provider(id: "gmx"))

        do {
            try await store.addWithPassword(provider: gmx, address: "me@gmx.de", password: "wrong")
            XCTFail("A wrong password must not be kept")
        } catch {}
        XCTAssertTrue(store.accounts.isEmpty)
        XCTAssertTrue(secrets.all.isEmpty)

        let account = try await store.addWithPassword(provider: gmx, address: "Me@GMX.de", password: "right")
        XCTAssertEqual(account.host, "imap.gmx.net")
        XCTAssertEqual(account.address, "me@gmx.de")
        XCTAssertEqual(store.waiting.map(\.uid), [1], "Only mail from people")
        XCTAssertEqual(secrets.all.count, 1)
        let stored = try XCTUnwrap(UserDefaults(suiteName: suiteName)).dictionaryRepresentation()
            .values.compactMap { $0 as? Data }.map { String(decoding: $0, as: UTF8.self) }.joined()
        XCTAssertFalse(stored.contains("right"), "The password never reaches preferences")
        XCTAssertEqual(preferences.mailAccounts.count, 1)

        do {
            try await store.addWithPassword(provider: gmx, address: "me@gmx.de", password: "right")
            XCTFail("The same mailbox must not be added twice")
        } catch {}

        // The preview is kept for the next launch.
        let reopened = MailStore(preferences: preferences, secrets: secrets, directory: directory, reader: reader)
        XCTAssertEqual(reopened.waiting.map(\.uid), [1])
    }

    @MainActor
    func testCheckingSettingAsideAndRemoving() async throws {
        let reader = StubReader()
        reader.messages = [message(1, from: "Anna <anna@example.org>")]
        let secrets = MemorySecrets()
        let (store, preferences) = try makeStore(reader, secrets: secrets)
        let account = try await store.addWithPassword(provider: try XCTUnwrap(MailProvider.provider(id: "gmx")),
                                                      address: "me@gmx.de", password: "right")

        reader.messages = [message(1, from: "Anna <anna@example.org>"), message(2, from: "Ben <ben@example.org>")]
        await store.check(account.id)
        XCTAssertEqual(Set(store.waiting.map(\.uid)), [1, 2])

        let first = try XCTUnwrap(store.waiting.first { $0.uid == 1 })
        store.dismiss(first)
        XCTAssertEqual(store.waiting.map(\.uid), [2])
        XCTAssertEqual(preferences.mailDismissed, [first.id])

        reader.acceptedPassword = "changed"
        await store.check(account.id)
        XCTAssertNotNil(store.account(account.id)?.lastError, "A failed check shows its error")
        XCTAssertEqual(store.waiting.map(\.uid), [2], "and keeps the last preview")

        store.update(account.id) { $0.isEnabled = false }
        XCTAssertTrue(store.waiting.isEmpty)

        store.remove(account.id)
        XCTAssertTrue(store.accounts.isEmpty)
        XCTAssertTrue(secrets.all.isEmpty)
        XCTAssertTrue(preferences.mailDismissed.isEmpty)
    }

    @MainActor
    func testSignInWithPKCEAndRefresh() async throws {
        let reader = StubReader()
        reader.messages = [message(1, from: "Anna <anna@example.org>")]
        let secrets = MemorySecrets()
        let authorizer = StubAuthorizer()
        let exchanger = StubExchanger()
        exchanger.answers = [#"{"access_token":"access-1","refresh_token":"refresh-1","expires_in":30}"#,
                             #"{"access_token":"access-2","expires_in":3600}"#]
        let microsoft = try XCTUnwrap(OAuthConfiguration.make(.microsoft, clientID: "client", bundleID: "com.example.standard"))
        let (store, _) = try makeStore(reader, secrets: secrets, authorizer: authorizer, exchanger: exchanger, oauth: [microsoft])
        let outlook = try XCTUnwrap(MailProvider.provider(id: "outlook"))
        XCTAssertTrue(store.providers.contains(outlook), "Offered once its client ID is configured")

        let account = try await store.addWithSignIn(provider: outlook, address: "me@outlook.com")
        XCTAssertEqual(account.auth, .oauth)
        XCTAssertTrue(authorizer.requested?.absoluteString.contains("code_challenge_method=S256") ?? false)
        XCTAssertTrue(exchanger.forms.first?.contains("code=the-code") ?? false)
        XCTAssertTrue(exchanger.forms.first?.contains("code_verifier=") ?? false)
        XCTAssertFalse(exchanger.forms.first?.contains("client_secret") ?? true)

        // The first token expires within a minute, so the next check refreshes it.
        reader.acceptedToken = "access-2"
        await store.check(account.id)
        XCTAssertNil(store.account(account.id)?.lastError)
        XCTAssertTrue(exchanger.forms.last?.contains("refresh_token=refresh-1") ?? false)
        XCTAssertEqual(reader.credentials.last, "token:access-2")
    }

    @MainActor
    func testOAuthOnlyProvidersAreHiddenWithoutAClientID() throws {
        let (store, _) = try makeStore(StubReader(), secrets: MemorySecrets())
        XCTAssertFalse(store.providers.contains { $0.id == "outlook" })
        XCTAssertTrue(store.providers.contains { $0.id == "gmail" }, "Gmail stays available with an app password")
    }

    @MainActor
    func testAReplyIsSentFiledAndLeavesTheList() async throws {
        let reader = StubReader()
        reader.messages = [message(1, from: "Anna <anna@example.org>"), message(2, from: "Ben <ben@example.org>")]
        let sender = StubSender()
        let (store, preferences) = try makeStore(reader, secrets: MemorySecrets(), sender: sender)
        preferences.displayName = "Me Myself"
        let account = try await store.addWithPassword(provider: try XCTUnwrap(MailProvider.provider(id: "gmx")),
                                                      address: "me@gmx.de", password: "right")
        XCTAssertTrue(store.canSend)
        XCTAssertEqual(store.sendingAccount?.id, account.id, "The first mailbox sends")

        let anna = try XCTUnwrap(store.waiting.first { $0.uid == 1 })
        let draft = MailDraft(accountID: anna.accountID, mail: MailReply.to(anna, body: "Yes, Friday works."), replyingTo: anna.id)
        store.saveDraft(draft)
        XCTAssertEqual(store.drafts.map(\.id), [draft.id])

        let note = try await store.send(draft)
        XCTAssertNil(note)
        let sent = try XCTUnwrap(sender.sent.first)
        XCTAssertEqual(sent.from, "me@gmx.de")
        XCTAssertEqual(sent.to, ["anna@example.org"])
        XCTAssertTrue(sent.message.contains("From: Me Myself <me@gmx.de>\r\n"))
        XCTAssertTrue(sent.message.contains("In-Reply-To: <m1@x>\r\n"))
        XCTAssertTrue(sent.message.contains("Subject: Re: Question 1\r\n"))
        XCTAssertEqual(sender.filed.map(\.role), [.sent], "GMX does not keep a copy of mail sent over SMTP")
        XCTAssertEqual(sender.answered, [1])
        XCTAssertEqual(store.waiting.map(\.uid), [2], "The answered message leaves the list")
        XCTAssertTrue(store.drafts.isEmpty)
    }

    @MainActor
    func testAFailedSendKeepsEverything() async throws {
        let reader = StubReader()
        reader.messages = [message(1, from: "Anna <anna@example.org>")]
        let sender = StubSender()
        sender.failure = SMTPError.recipientRefused("anna@example.org", "550 No such user")
        let (store, _) = try makeStore(reader, secrets: MemorySecrets(), sender: sender)
        try await store.addWithPassword(provider: try XCTUnwrap(MailProvider.provider(id: "gmx")), address: "me@gmx.de", password: "right")
        let anna = try XCTUnwrap(store.waiting.first)
        let draft = MailDraft(accountID: anna.accountID, mail: MailReply.to(anna, body: "Hi"), replyingTo: anna.id)
        store.saveDraft(draft)

        do {
            try await store.send(draft)
            XCTFail("The refusal must reach the user")
        } catch {
            XCTAssertTrue((error as? LocalizedError)?.errorDescription?.contains("550 No such user") ?? false)
        }
        XCTAssertEqual(store.drafts.map(\.id), [draft.id], "The draft stays")
        XCTAssertEqual(store.waiting.map(\.uid), [1], "and so does the message")
        XCTAssertTrue(sender.filed.isEmpty)
        XCTAssertTrue(sender.answered.isEmpty)

        do {
            try await store.send(MailDraft(mail: OutgoingMail(subject: "No one")))
            XCTFail("A message without recipients is not sent")
        } catch {
            XCTAssertEqual((error as? LocalizedError)?.errorDescription, "Add who it goes to.")
        }
    }

    @MainActor
    func testDraftsGoToTheMailboxAndTheSendingMailboxCanChange() async throws {
        let reader = StubReader()
        let sender = StubSender()
        let secrets = MemorySecrets()
        let (store, preferences) = try makeStore(reader, secrets: secrets, sender: sender)
        let gmx = try await store.addWithPassword(provider: try XCTUnwrap(MailProvider.provider(id: "gmx")), address: "me@gmx.de", password: "right")
        let gmail = try await store.addWithPassword(provider: try XCTUnwrap(MailProvider.provider(id: "gmail")), address: "me@gmail.com",
                                                    password: "right")
        XCTAssertEqual(store.sendingAccount?.id, gmx.id, "A second mailbox does not take over")
        store.setSendingAccount(gmail.id)
        XCTAssertEqual(preferences.mailSettings.sendingAccountID, gmail.id)

        let draft = MailDraft(mail: OutgoingMail(to: [MailAddress(name: "", email: "ben@example.org")], subject: "Plan", body: "Later"))
        store.saveDraft(draft)
        let account = try await store.saveToDrafts(draft)
        XCTAssertEqual(account.id, gmail.id)
        XCTAssertEqual(sender.filed.map(\.role), [.drafts])
        XCTAssertEqual(sender.filed.first?.mailbox, "me@gmail.com")
        XCTAssertTrue(store.drafts.isEmpty, "The draft moved into the mailbox")

        // Gmail files sent mail itself: no second copy.
        try await store.send(MailDraft(mail: OutgoingMail(to: [MailAddress(name: "", email: "ben@example.org")], subject: "Hi", body: "Hi")))
        XCTAssertEqual(sender.filed.map(\.role), [.drafts])

        // Removing the sending mailbox falls back to the other one; its drafts stay.
        let kept = MailDraft(accountID: gmail.id, mail: OutgoingMail(subject: "Keep me"))
        store.saveDraft(kept)
        store.remove(gmail.id)
        XCTAssertEqual(store.sendingAccount?.id, gmx.id)
        XCTAssertEqual(store.drafts.map(\.id), [kept.id])
        XCTAssertNil(store.drafts.first?.accountID)

        // Drafts are kept for the next launch, and "Delete all data" removes them.
        let reopened = MailStore(preferences: preferences, secrets: secrets, directory: directory, reader: reader, sender: sender)
        XCTAssertEqual(reopened.drafts.map(\.id), [kept.id])
        reopened.removeAll()
        XCTAssertTrue(reopened.drafts.isEmpty)
        XCTAssertNil(preferences.mailSettings.sendingAccountID)
    }

    @MainActor
    func testClaudeDraftsWaitForTheUserAndReplaceOnlyTheirOwn() async throws {
        let reader = StubReader()
        reader.messages = [message(1, from: "Anna <anna@example.org>")]
        let (store, _) = try makeStore(reader, secrets: MemorySecrets(), sender: StubSender())
        let gmx = try await store.addWithPassword(provider: try XCTUnwrap(MailProvider.provider(id: "gmx")), address: "me@gmx.de", password: "right")
        let anna = try XCTUnwrap(store.waiting.first)
        let start = Date(timeIntervalSince1970: 1_800_000_000)

        // The user's own reply stays when Claude writes one.
        let mine = MailDraft(accountID: gmx.id, mail: MailReply.to(anna, body: "My words"), replyingTo: anna.id)
        store.saveDraft(mine, now: start)
        let first = try store.addClaudeDraft(EmailDraftRequest(replyTo: anna.id, body: "Claude's words"), id: UUID(),
                                             now: start.addingTimeInterval(60))
        XCTAssertEqual(first.author, .claude)
        XCTAssertEqual(first.accountID, gmx.id)
        XCTAssertEqual(first.mail.subject, "Re: Question 1")
        XCTAssertEqual(Set(store.drafts.map(\.id)), [mine.id, first.id])

        // A newer draft of Claude's for the same mail replaces the untouched one…
        let second = try store.addClaudeDraft(EmailDraftRequest(replyTo: anna.id, body: "Shorter"), id: UUID(),
                                              now: start.addingTimeInterval(120))
        XCTAssertEqual(Set(store.drafts.map(\.id)), [mine.id, second.id])
        // …but not one the user changed.
        var edited = second
        edited.mail.body = "Shorter, and edited"
        store.saveDraft(edited, now: start.addingTimeInterval(180))
        let third = try store.addClaudeDraft(EmailDraftRequest(replyTo: anna.id, body: "Again"), id: UUID(),
                                             now: start.addingTimeInterval(240))
        XCTAssertEqual(Set(store.drafts.map(\.id)), [mine.id, second.id, third.id])

        // Claude sees the waiting mail and its own drafts, never the user's.
        let share = store.share
        XCTAssertEqual(share.accounts.map(\.id), [gmx.id])
        XCTAssertEqual(share.waiting.map(\.id), [anna.id])
        XCTAssertEqual(Set(share.drafts.map(\.id)), [second.id, third.id])

        XCTAssertThrowsError(try store.addClaudeDraft(EmailDraftRequest(replyTo: "nope-1", body: "x"), id: UUID()))
    }
}
