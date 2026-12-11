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
    private func makeStore(_ reader: StubReader, secrets: MemorySecrets, authorizer: StubAuthorizer? = nil,
                           exchanger: StubExchanger = StubExchanger(), oauth: [OAuthConfiguration] = []) throws -> (MailStore, PreferencesStore) {
        let preferences = PreferencesStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
        let store = MailStore(preferences: preferences, secrets: secrets, directory: directory, reader: reader,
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
}
