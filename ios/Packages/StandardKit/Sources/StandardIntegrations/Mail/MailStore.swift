import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation
import StandardCore
import StandardData

/// How STANDARD signs in to one mailbox for one check.
public enum MailCredential: Sendable {
    case password(String)
    case accessToken(String)
}

/// Reads a mailbox (IMAP over TLS, read only): the unanswered messages of the last two weeks
/// with their headers. A protocol so tests and Linux run without the network.
public protocol MailboxReading: Sendable {
    func recentUnanswered(account: MailAccount, credential: MailCredential, since: Date, calendar: Calendar) async throws -> [IMAPFetchedMessage]
}

/// Sends mail and files it in the mailbox, only when the user taps Send or Save to Drafts.
/// A protocol so tests and Linux run without the network.
public protocol MailSending: Sendable {
    func send(_ message: Data, from sender: String, to recipients: [String], account: MailAccount, credential: MailCredential) async throws
    /// Adds a message to the Drafts or Sent folder (IMAP APPEND).
    func file(_ message: Data, as role: IMAP.FolderRole, account: MailAccount, credential: MailCredential) async throws
    /// Marks the message the user answered, as mail apps do (\Answered).
    func markAnswered(uid: UInt32, account: MailAccount, credential: MailCredential) async throws
}

/// Shows the provider's sign-in page and returns the redirect (ASWebAuthenticationSession on iOS).
@MainActor
public protocol OAuthAuthorizing: AnyObject {
    func authorize(url: URL, callbackScheme: String) async throws -> URL
}

/// Posts a form to a token endpoint.
public protocol OAuthTokenExchanging: Sendable {
    func post(_ url: URL, form: Data) async throws -> Data
}

public struct URLSessionTokenExchanger: OAuthTokenExchanging {
    public init() {}

    public func post(_ url: URL, form: Data) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = form
        request.timeoutInterval = 20
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, _) = try await session.data(for: request)
        return data
    }
}

/// OAuth client IDs from Info.plist (`StandardGoogleClientID`, `StandardMicrosoftClientID`, set
/// from the xcconfig). Empty means that provider's sign-in is not offered.
public enum MailOAuthSettings {
    public static func fromBundle(_ bundle: Bundle = .main) -> [OAuthConfiguration] {
        let bundleID = bundle.bundleIdentifier ?? ""
        func value(_ key: String) -> String? { bundle.object(forInfoDictionaryKey: key) as? String }
        return [OAuthConfiguration.make(.google, clientID: value("StandardGoogleClientID"), bundleID: bundleID),
                OAuthConfiguration.make(.microsoft, clientID: value("StandardMicrosoftClientID"), bundleID: bundleID)].compactMap { $0 }
    }
}

public struct MailError: Error, LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// The mailboxes STANDARD reads, the messages that wait for a reply and the drafts the user or
/// Claude wrote. A mailbox is written to only when the user taps Send or Save to Drafts;
/// message text is never fetched; none of this goes to the backend unless the user lets
/// Claude see Mail.
@MainActor
@Observable
public final class MailStore {
    public private(set) var checking: Set<UUID> = []
    /// Drafts on this device, newest first.
    public private(set) var drafts: [MailDraft] = []
    @ObservationIgnored public var onChange: (() -> Void)?

    private var results: [UUID: [MailWaitingMessage]] = [:]
    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let secrets: SecretStore
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let reader: MailboxReading?
    @ObservationIgnored private let sender: MailSending?
    @ObservationIgnored private let authorizer: OAuthAuthorizing?
    @ObservationIgnored private let exchanger: OAuthTokenExchanging
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored public let oauth: [OAuthProviderID: OAuthConfiguration]

    public init(preferences: PreferencesStore, secrets: SecretStore, directory: URL, reader: MailboxReading?,
                sender: MailSending? = nil, authorizer: OAuthAuthorizing? = nil,
                exchanger: OAuthTokenExchanging = URLSessionTokenExchanger(), oauth: [OAuthConfiguration] = [],
                calendar: Calendar = .current) {
        self.preferences = preferences
        self.secrets = secrets
        self.directory = directory
        self.reader = reader
        self.sender = sender
        self.authorizer = authorizer
        self.exchanger = exchanger
        self.calendar = calendar
        self.oauth = Dictionary(oauth.map { ($0.provider, $0) }, uniquingKeysWith: { first, _ in first })
        results = Self.loadCache(from: directory)
        drafts = Self.loadDrafts(from: directory)
    }

    /// False where this build cannot reach mail servers (previews, Linux).
    public var isAvailable: Bool { reader != nil }
    public var accounts: [MailAccount] { preferences.mailAccounts }
    public var hasAccounts: Bool { !accounts.isEmpty }

    /// Providers offered when adding a mailbox: OAuth-only ones need their client ID configured.
    public var providers: [MailProvider] {
        MailProvider.available(configured: authorizer == nil ? [] : Set(oauth.keys))
    }

    /// Waiting messages of enabled mailboxes, not set aside, direct and newest first.
    public var waiting: [MailWaitingMessage] {
        let enabled = Set(accounts.filter(\.isEnabled).map(\.id))
        let dismissed = Set(preferences.mailDismissed)
        return NeedsReply.sorted(results.filter { enabled.contains($0.key) }.flatMap(\.value).filter { !dismissed.contains($0.id) })
    }

    public func account(_ id: UUID) -> MailAccount? { accounts.first { $0.id == id } }

    /// A message that still waits, by `MailWaitingMessage.id`.
    public func waitingMessage(_ id: String?) -> MailWaitingMessage? {
        guard let id else { return nil }
        return results.values.lazy.flatMap { $0 }.first { $0.id == id }
    }

    // MARK: Sending

    /// False where this build cannot reach mail servers (previews, Linux, UI tests).
    public var canSend: Bool { sender != nil }

    /// The mailbox new mail is sent from (Settings → Mail).
    public var sendingAccount: MailAccount? { preferences.mailSettings.sendingAccount(in: accounts) }

    public func setSendingAccount(_ id: UUID) {
        preferences.mailSettings.sendingAccountID = id
        onChange?()
    }

    /// The mailbox a draft goes out from: its own while that is on, else the default one.
    public func account(for draft: MailDraft) -> MailAccount? {
        if let id = draft.accountID, let own = account(id), own.isEnabled { return own }
        return sendingAccount
    }

    /// Sends the draft over SMTP from its mailbox. Afterwards, without failing the send: a copy
    /// goes into Sent where the provider does not do that itself, an answered message is marked
    /// and leaves "Waiting for your reply", and the draft is gone. Returns a note for the user
    /// when one of those could not be done.
    @discardableResult
    public func send(_ draft: MailDraft, now: Date = Date()) async throws -> String? {
        guard let sender else { throw MailError("Sending mail is not available in this build.") }
        guard let account = account(for: draft) else { throw MailError("Connect a mailbox in Settings → Mail to send from.") }
        if let problem = draft.mail.problem() { throw MailError(problem) }
        let message = compose(draft, from: account, now: now)
        let credential = try await credential(for: account, now: now)
        do {
            try await sender.send(message, from: account.address, to: draft.mail.recipients.map(\.email), account: account,
                                  credential: credential)
        } catch SMTPError.signInFailed(let text) where account.auth == .oauth {
            // Sign-ins from before sending existed do not allow it.
            throw MailError("\(SMTPError.signInFailed(text).errorDescription ?? "") To allow sending, remove the mailbox in Settings → Mail and sign in again.")
        }
        deleteDraft(draft.id)
        var note: String?
        if !account.serverKeepsSentCopy {
            do {
                try await sender.file(message, as: .sent, account: account, credential: credential)
            } catch {
                note = "Sent. A copy could not be put into the Sent folder: \(Self.describe(error))"
            }
        }
        if let original = waitingMessage(draft.replyingTo) {
            if let mailbox = self.account(original.accountID), let originalCredential = try? await self.credential(for: mailbox, now: now) {
                try? await sender.markAnswered(uid: original.uid, account: mailbox, credential: originalCredential)
            }
            results[original.accountID]?.removeAll { $0.id == original.id }
            saveCache()
            onChange?()
        }
        return note
    }

    /// Puts the draft into its mailbox's Drafts folder, where the user's mail app shows it, and
    /// removes it here. Returns the mailbox, to open the right app.
    @discardableResult
    public func saveToDrafts(_ draft: MailDraft, now: Date = Date()) async throws -> MailAccount {
        guard let sender else { throw MailError("Saving drafts is not available in this build.") }
        guard let account = account(for: draft) else { throw MailError("Connect a mailbox in Settings → Mail first.") }
        if let wrong = draft.mail.recipients.first(where: { !MailComposer.isSendableAddress($0.email) }) {
            throw MailError("“\(wrong.email)” is not an address Life OS can use.")
        }
        let credential = try await credential(for: account, now: now)
        try await sender.file(compose(draft, from: account, now: now), as: .drafts, account: account, credential: credential)
        deleteDraft(draft.id)
        return account
    }

    // MARK: Drafts

    /// Keeps a draft (new or changed), newest first; past `MailDraft.maxDrafts` the oldest go.
    public func saveDraft(_ draft: MailDraft, now: Date = Date()) {
        var draft = draft
        draft.updatedAt = now
        drafts.removeAll { $0.id == draft.id }
        drafts.insert(draft, at: 0)
        if drafts.count > MailDraft.maxDrafts { drafts = Array(drafts.prefix(MailDraft.maxDrafts)) }
        saveDrafts()
        onChange?()
    }

    public func deleteDraft(_ id: UUID) {
        guard drafts.contains(where: { $0.id == id }) else { return }
        drafts.removeAll { $0.id == id }
        saveDrafts()
        onChange?()
    }

    public func draft(_ id: UUID) -> MailDraft? { drafts.first { $0.id == id } }

    /// Keeps a draft Claude wrote (`draft_email`). It replaces Claude's earlier draft for the same
    /// mail while the user has not changed that one; the user's own drafts are never touched.
    @discardableResult
    public func addClaudeDraft(_ request: EmailDraftRequest, id: UUID, now: Date = Date()) throws -> MailDraft {
        let draft = try request.draft(id: id, accounts: accounts, original: waitingMessage(request.replyTo), now: now)
        if let replyTo = request.replyTo {
            drafts.removeAll { $0.replyingTo == replyTo && $0.isUntouchedClaudeDraft && $0.id != id }
        }
        saveDraft(draft, now: now)
        return draft
    }

    /// What Claude may see of mail when the user allows it under Settings → Claude.
    public var share: MailShare {
        MailShare(accounts: accounts, settings: preferences.mailSettings, waiting: waiting, drafts: drafts)
    }

    /// The message as it is sent, from the user's name and the mailbox's address.
    private func compose(_ draft: MailDraft, from account: MailAccount, now: Date) -> Data {
        let name = preferences.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return MailComposer.message(draft.mail, from: MailAddress(name: name, email: account.address),
                                    messageID: MailComposer.newMessageID(for: account.address), date: now)
    }

    // MARK: Adding

    /// Signs in once with the password and reads the inbox; only then is the mailbox kept.
    @discardableResult
    public func addWithPassword(provider: MailProvider, address: String, password: String, username: String? = nil,
                                host: String? = nil, port: Int? = nil, label: String = "", now: Date = Date()) async throws -> MailAccount {
        let address = address.trimmingCharacters(in: .whitespaces)
        guard provider.supportsPassword else { throw MailError("\(provider.name) needs “Sign in” instead of a password.") }
        let host = (host ?? provider.host).trimmingCharacters(in: .whitespaces).lowercased()
        let account = try newAccount(provider: provider, address: address, username: username, host: host, port: port ?? provider.port,
                                     auth: .password, label: label, now: now)
        guard !password.isEmpty else { throw MailError("Enter the password.") }
        try await connect(account, credential: .password(password), now: now)
        secrets.set(Data(password.utf8), for: Self.passwordKey(account.id))
        return finishAdding(account, now: now)
    }

    /// Opens the provider's sign-in page (OAuth with PKCE), then reads the inbox once.
    @discardableResult
    public func addWithSignIn(provider: MailProvider, address: String, label: String = "", now: Date = Date()) async throws -> MailAccount {
        let address = address.trimmingCharacters(in: .whitespaces)
        guard let id = provider.oauth, let configuration = oauth[id], let authorizer else {
            throw MailError("Sign-in with \(provider.name) is not set up in this build.")
        }
        let account = try newAccount(provider: provider, address: address, username: address, host: provider.host, port: provider.port,
                                     auth: .oauth, label: label, now: now)
        let pkce = PKCE(random: Self.randomBytes(32))
        let state = OAuth.base64URL(Data(Self.randomBytes(16)))
        let callback = try await authorizer.authorize(url: configuration.authorizationURL(state: state, pkce: pkce, loginHint: address),
                                                      callbackScheme: configuration.callbackScheme)
        let code = try configuration.code(from: callback, state: state)
        let data = try await exchanger.post(configuration.tokenURL, form: configuration.tokenRequestBody(code: code, verifier: pkce.verifier))
        let tokens = try OAuthTokens.parse(data, now: now)
        try await connect(account, credential: .accessToken(tokens.accessToken), now: now)
        saveTokens(tokens, for: account.id)
        return finishAdding(account, now: now)
    }

    /// A new password for a mailbox (after it was changed at the provider); checked first.
    public func updatePassword(_ id: UUID, password: String, now: Date = Date()) async throws {
        guard let account = account(id), account.auth == .password else { return }
        try await connect(account, credential: .password(password), now: now)
        secrets.set(Data(password.utf8), for: Self.passwordKey(id))
        update(id) { $0.lastError = nil }
        await check(id, now: now)
    }

    // MARK: Checking

    /// Checks mailboxes not checked in the last 15 minutes (Home appears, app becomes active).
    public func checkIfNeeded(now: Date = Date()) async {
        for account in accounts where account.needsCheck(now: now) { await check(account.id, now: now) }
    }

    /// Every enabled mailbox (pull to refresh).
    public func checkAll(now: Date = Date()) async {
        for account in accounts where account.isEnabled { await check(account.id, now: now) }
    }

    public func check(_ id: UUID, now: Date = Date()) async {
        guard let account = account(id), account.isEnabled, reader != nil, !checking.contains(id) else { return }
        checking.insert(id)
        defer { checking.remove(id) }
        do {
            let credential = try await credential(for: account, now: now)
            let found = try await read(account, credential: credential, now: now)
            results[id] = found
            update(id) {
                $0.lastCheck = now
                $0.lastError = nil
            }
            pruneDismissed()
            saveCache()
            onChange?()
        } catch {
            update(id) {
                $0.lastCheck = now
                $0.lastError = Self.describe(error)
            }
        }
    }

    // MARK: Changing and removing

    /// Label, aliases, on or off. Server, address and sign-in stay as added.
    public func update(_ id: UUID, _ change: (inout MailAccount) -> Void) {
        guard let index = preferences.mailAccounts.firstIndex(where: { $0.id == id }) else { return }
        var account = preferences.mailAccounts[index]
        let before = account
        change(&account)
        account.id = before.id
        account.host = before.host
        account.port = before.port
        account.address = before.address
        account.username = before.username
        account.auth = before.auth
        account.providerID = before.providerID
        guard account != before else { return }
        preferences.mailAccounts[index] = account
        if account.isEnabled != before.isEnabled || account.aliases != before.aliases { onChange?() }
    }

    /// Removes the mailbox from STANDARD (its password or sign-in and the preview); the
    /// mailbox itself is not touched. The UI confirms first.
    public func remove(_ id: UUID) {
        preferences.mailAccounts.removeAll { $0.id == id }
        secrets.set(nil, for: Self.passwordKey(id))
        secrets.set(nil, for: Self.tokenKey(id))
        results[id] = nil
        if preferences.mailSettings.sendingAccountID == id { preferences.mailSettings.sendingAccountID = nil }
        // Its drafts stay and go out from the default mailbox.
        if drafts.contains(where: { $0.accountID == id }) {
            drafts = drafts.map { draft in
                var draft = draft
                if draft.accountID == id { draft.accountID = nil }
                return draft
            }
            saveDrafts()
        }
        pruneDismissed()
        saveCache()
        onChange?()
    }

    /// Everything, for "Delete all data".
    public func removeAll() {
        for account in accounts {
            secrets.set(nil, for: Self.passwordKey(account.id))
            secrets.set(nil, for: Self.tokenKey(account.id))
        }
        results = [:]
        drafts = []
        try? FileManager.default.removeItem(at: directory)
        preferences.mailAccounts = []
        preferences.mailDismissed = []
        preferences.mailSettings = MailPreferences()
    }

    /// Sets a message aside on Home (the mailbox is not changed).
    public func dismiss(_ message: MailWaitingMessage) {
        guard !preferences.mailDismissed.contains(message.id) else { return }
        preferences.mailDismissed.append(message.id)
        onChange?()
    }

    public func restoreDismissed() {
        preferences.mailDismissed = []
        onChange?()
    }

    // MARK: Private

    static func passwordKey(_ id: UUID) -> String { "mail.password.\(id.uuidString)" }
    static func tokenKey(_ id: UUID) -> String { "mail.oauth.\(id.uuidString)" }

    private func newAccount(provider: MailProvider, address: String, username: String?, host: String, port: Int,
                            auth: MailAuthMethod, label: String, now: Date) throws -> MailAccount {
        guard reader != nil else { throw MailError("Mail is not available in this build.") }
        guard accounts.count < MailAccount.maxAccounts else { throw MailError("You can connect up to \(MailAccount.maxAccounts) mailboxes.") }
        guard MailProvider.isValidAddress(address) else { throw MailError("Enter a valid email address.") }
        guard MailProvider.isValidHost(host) else { throw MailError("Enter the mail server's name, such as imap.example.org.") }
        guard (1...65_535).contains(port) else { throw MailError("Enter a port between 1 and 65535 (usually 993).") }
        let user = (username?.trimmingCharacters(in: .whitespaces)).flatMap { $0.isEmpty ? nil : $0 } ?? address
        if accounts.contains(where: { $0.host == host && $0.username.lowercased() == user.lowercased() }) {
            throw MailError("This mailbox is already connected.")
        }
        return MailAccount(providerID: provider.id, address: address.lowercased(), label: label.trimmingCharacters(in: .whitespaces),
                           host: host, port: port, username: user, auth: auth, addedAt: now)
    }

    private func connect(_ account: MailAccount, credential: MailCredential, now: Date) async throws {
        results[account.id] = try await read(account, credential: credential, now: now)
    }

    private func finishAdding(_ account: MailAccount, now: Date) -> MailAccount {
        var account = account
        account.lastCheck = now
        preferences.mailAccounts.append(account)
        if preferences.mailSettings.sendingAccountID.flatMap({ self.account($0) }) == nil {
            preferences.mailSettings.sendingAccountID = account.id
        }
        saveCache()
        onChange?()
        return account
    }

    private func read(_ account: MailAccount, credential: MailCredential, now: Date) async throws -> [MailWaitingMessage] {
        guard let reader else { throw MailError("Mail is not available in this build.") }
        let since = calendar.date(byAdding: .day, value: -NeedsReply.windowDays, to: now) ?? now
        let messages = try await reader.recentUnanswered(account: account, credential: credential, since: since, calendar: calendar)
        return NeedsReply.waiting(messages, account: account, now: now)
    }

    private func credential(for account: MailAccount, now: Date) async throws -> MailCredential {
        switch account.auth {
        case .password:
            guard let data = secrets.data(for: Self.passwordKey(account.id)), let password = String(data: data, encoding: .utf8) else {
                throw MailError("The password is missing on this device. Enter it again in Settings → Mail.")
            }
            return .password(password)
        case .oauth:
            guard let data = secrets.data(for: Self.tokenKey(account.id)),
                  let tokens = try? JSONDecoder().decode(OAuthTokens.self, from: data) else { throw OAuthError.signInExpired }
            if tokens.isValid(now: now) { return .accessToken(tokens.accessToken) }
            guard let refresh = tokens.refreshToken, let provider = MailProvider.provider(id: account.providerID)?.oauth,
                  let configuration = oauth[provider] else { throw OAuthError.signInExpired }
            let answer = try await exchanger.post(configuration.tokenURL, form: configuration.refreshRequestBody(refreshToken: refresh))
            let renewed = try OAuthTokens.parse(answer, now: now, previous: tokens)
            saveTokens(renewed, for: account.id)
            return .accessToken(renewed.accessToken)
        }
    }

    private func saveTokens(_ tokens: OAuthTokens, for id: UUID) {
        if let data = try? JSONEncoder().encode(tokens) { secrets.set(data, for: Self.tokenKey(id)) }
    }

    private func pruneDismissed() {
        let current = Set(results.values.flatMap { $0.map(\.id) })
        let kept = preferences.mailDismissed.filter(current.contains)
        if kept.count != preferences.mailDismissed.count { preferences.mailDismissed = kept }
    }

    private var cacheFile: URL { directory.appending(path: "waiting.json") }

    private func saveCache() {
        let known = Set(accounts.map(\.id))
        let kept = results.filter { known.contains($0.key) }.mapValues { $0 }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let entries = Dictionary(uniqueKeysWithValues: kept.map { ($0.key.uuidString, $0.value) })
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: cacheFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private var draftsFile: URL { directory.appending(path: "drafts.json") }

    private func saveDrafts() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(drafts) else { return }
        try? data.write(to: draftsFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static func loadDrafts(from directory: URL) -> [MailDraft] {
        guard let data = try? Data(contentsOf: directory.appending(path: "drafts.json")),
              let drafts = try? JSONDecoder().decode([MailDraft].self, from: data) else { return [] }
        return drafts
    }

    private static func loadCache(from directory: URL) -> [UUID: [MailWaitingMessage]] {
        guard let data = try? Data(contentsOf: directory.appending(path: "waiting.json")),
              let entries = try? JSONDecoder().decode([String: [MailWaitingMessage]].self, from: data) else { return [:] }
        return Dictionary(uniqueKeysWithValues: entries.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } })
    }

    static func randomBytes(_ count: Int) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    }

    static func describe(_ error: Error) -> String {
        if let error = error as? LocalizedError, let text = error.errorDescription { return text }
        if let error = error as? ToolWriteError { return error.message }
        return (error as NSError).localizedDescription
    }
}
