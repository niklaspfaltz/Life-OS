import Foundation

/// An email account STANDARD reads (IMAP) to show mail that waits for a reply, and sends from
/// when the user taps Send (SMTP). The password or sign-in token is kept in the Keychain on the
/// device, never here.
public struct MailAccount: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var providerID: String
    public var address: String
    /// Shown in lists, e.g. "Work" or the address.
    public var label: String
    public var host: String
    public var port: Int
    public var username: String
    public var auth: MailAuthMethod
    /// More addresses of the same mailbox (aliases), so mail from yourself is never listed.
    public var aliases: [String]
    public var isEnabled: Bool
    public var addedAt: Date
    public var lastCheck: Date?
    public var lastError: String?
    /// The outgoing server when it is not the provider's usual one (set in Settings → Mail).
    public var smtp: SMTPServer?

    public init(id: UUID = UUID(), providerID: String, address: String, label: String = "", host: String, port: Int = 993,
                username: String, auth: MailAuthMethod, aliases: [String] = [], isEnabled: Bool = true, addedAt: Date = Date(),
                lastCheck: Date? = nil, lastError: String? = nil, smtp: SMTPServer? = nil) {
        self.id = id
        self.providerID = providerID
        self.address = address
        self.label = label
        self.host = host
        self.port = port
        self.username = username
        self.auth = auth
        self.aliases = aliases
        self.isEnabled = isEnabled
        self.addedAt = addedAt
        self.lastCheck = lastCheck
        self.lastError = lastError
        self.smtp = smtp
    }

    /// Where mail from this mailbox is sent: as set, the provider's server, or one named like
    /// the incoming server (imap.example.org → smtp.example.org, TLS on 465).
    public var outgoingServer: SMTPServer {
        if let smtp { return smtp }
        if let known = MailProvider.provider(id: providerID)?.smtp { return known }
        let lower = host.lowercased()
        for prefix in ["imaps.", "imap."] where lower.hasPrefix(prefix) {
            return SMTPServer(host: "smtp." + lower.dropFirst(prefix.count), port: 465, security: .tls)
        }
        return SMTPServer(host: lower, port: 465, security: .tls)
    }

    /// The provider files mail sent over SMTP in Sent itself, so Life OS does not add a copy.
    public var serverKeepsSentCopy: Bool { MailProvider.provider(id: providerID)?.keepsSentCopy ?? false }

    public var displayName: String { label.trimmingCharacters(in: .whitespaces).isEmpty ? address : label }

    /// Gmail and Google Workspace, which file advertising under categories.
    public var isGmail: Bool { ["imap.gmail.com", "imap.googlemail.com"].contains(host.lowercased()) }

    /// Every address that is "you" for this mailbox, lowercased.
    public var ownAddresses: Set<String> {
        Set(([address, username] + aliases).map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { $0.contains("@") })
    }

    public static let maxAccounts = 8
    /// Mail is checked again after this long, when Home is shown.
    public static let checkInterval: TimeInterval = 15 * 60

    public func needsCheck(now: Date) -> Bool {
        guard isEnabled else { return false }
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= Self.checkInterval
    }
}

public enum MailAuthMethod: String, Codable, Hashable, Sendable {
    /// The mailbox password or an app password, sent with IMAP LOGIN over TLS.
    case password
    /// OAuth 2.0 sign-in (XOAUTH2); the refresh token is in the Keychain.
    case oauth
}

/// Email providers with their IMAP servers and how to sign in. Only TLS on port 993 is used.
public struct MailProvider: Identifiable, Hashable, Sendable {
    public enum PasswordKind: String, Hashable, Sendable {
        /// The normal mailbox password.
        case mailbox
        /// A separate app password the provider creates for other apps.
        case app
    }

    public let id: String
    public let name: String
    public let host: String
    public let port: Int
    /// Domains that pick this provider from an address.
    public let domains: [String]
    public let passwordKind: PasswordKind?
    /// Set when the provider supports OAuth sign-in (shown only when a client ID is configured).
    public let oauth: OAuthProviderID?
    public let steps: [String]

    public var supportsPassword: Bool { passwordKind != nil }

    public static let custom = MailProvider(id: "custom", name: "Other (IMAP)", host: "", port: 993, domains: [], passwordKind: .mailbox,
                                            oauth: nil, steps: ["Enter your mail server (IMAP, SSL/TLS, usually port 993), user name and password. Your provider's help pages list them."])

    public static let all: [MailProvider] = [
        MailProvider(id: "icloud", name: "iCloud Mail", host: "imap.mail.me.com", port: 993, domains: ["icloud.com", "me.com", "mac.com"],
                     passwordKind: .app, oauth: nil,
                     steps: ["Open account.apple.com → Sign-In and Security → App-Specific Passwords.",
                             "Create one named “Life OS” and enter it here with your iCloud address."]),
        MailProvider(id: "gmail", name: "Gmail", host: "imap.gmail.com", port: 993, domains: ["gmail.com", "googlemail.com"],
                     passwordKind: .app, oauth: .google,
                     steps: ["Turn on 2-Step Verification in your Google Account.",
                             "Open myaccount.google.com/apppasswords, create an app password named “Life OS” and enter it here."]),
        MailProvider(id: "outlook", name: "Outlook.com and Microsoft 365", host: "outlook.office365.com", port: 993,
                     domains: ["outlook.com", "outlook.de", "hotmail.com", "hotmail.de", "live.com", "live.de", "msn.com"],
                     passwordKind: nil, oauth: .microsoft,
                     steps: ["Sign in with Microsoft. Work accounts may need your company's approval."]),
        MailProvider(id: "yahoo", name: "Yahoo Mail", host: "imap.mail.yahoo.com", port: 993, domains: ["yahoo.com", "yahoo.de", "ymail.com"],
                     passwordKind: .app, oauth: nil,
                     steps: ["Open Yahoo Account Security → Generate app password.", "Enter it here with your Yahoo address."]),
        MailProvider(id: "aol", name: "AOL Mail", host: "imap.aol.com", port: 993, domains: ["aol.com", "aol.de"],
                     passwordKind: .app, oauth: nil,
                     steps: ["Open AOL Account Security → Generate app password.", "Enter it here with your AOL address."]),
        MailProvider(id: "gmx", name: "GMX", host: "imap.gmx.net", port: 993, domains: ["gmx.de", "gmx.net", "gmx.at", "gmx.ch", "gmx.com"],
                     passwordKind: .mailbox, oauth: nil,
                     steps: ["In GMX on the web, open E-Mail → Settings → POP3/IMAP and allow access by IMAP.",
                             "Enter your GMX address and password (an app password if you use two-factor sign-in)."]),
        MailProvider(id: "webde", name: "WEB.DE", host: "imap.web.de", port: 993, domains: ["web.de"],
                     passwordKind: .mailbox, oauth: nil,
                     steps: ["In WEB.DE on the web, open E-Mail → Settings → POP3/IMAP and allow access by IMAP.",
                             "Enter your WEB.DE address and password (an app password if you use two-factor sign-in)."]),
        MailProvider(id: "tonline", name: "T-Online", host: "secureimap.t-online.de", port: 993, domains: ["t-online.de", "magenta.de"],
                     passwordKind: .app, oauth: nil,
                     steps: ["In the T-Online E-Mail Center, open Settings → Passwords and create an email password for other apps.",
                             "Enter it here with your T-Online address."]),
        MailProvider(id: "freenet", name: "freenet Mail", host: "mx.freenet.de", port: 993, domains: ["freenet.de"],
                     passwordKind: .mailbox, oauth: nil,
                     steps: ["In freenet Mail on the web, allow access by email programs (IMAP) in the settings; it is off at first.",
                             "Enter your freenet address and password."]),
        MailProvider(id: "mailde", name: "mail.de", host: "imap.mail.de", port: 993, domains: ["mail.de"],
                     passwordKind: .mailbox, oauth: nil,
                     steps: ["Enter your mail.de address and password."]),
        MailProvider(id: "mailboxorg", name: "mailbox.org", host: "imap.mailbox.org", port: 993, domains: ["mailbox.org"],
                     passwordKind: .mailbox, oauth: nil,
                     steps: ["Enter your mailbox.org address and password (an app password if you set one up)."]),
        MailProvider(id: "ionos", name: "IONOS", host: "imap.ionos.de", port: 993, domains: ["ionos.de", "online.de"],
                     passwordKind: .mailbox, oauth: nil,
                     steps: ["Enter your IONOS email address and the password of that mailbox."]),
        MailProvider(id: "posteo", name: "Posteo", host: "posteo.de", port: 993, domains: ["posteo.de", "posteo.net", "posteo.org"],
                     passwordKind: .mailbox, oauth: nil,
                     steps: ["Enter your Posteo address and password."]),
        MailProvider(id: "bluewin", name: "Bluewin (Swisscom)", host: "imaps.bluewin.ch", port: 993, domains: ["bluewin.ch"],
                     passwordKind: .mailbox, oauth: nil,
                     steps: ["Enter your bluewin.ch address and its email password.",
                             "That password is set in My Swisscom next to your address; it is not your Swisscom login."]),
        MailProvider(id: "sunrise", name: "Sunrise Mail", host: "imap.sunrise.ch", port: 993, domains: ["sunrise.ch"],
                     passwordKind: .mailbox, oauth: nil,
                     steps: ["Enter your sunrise.ch address and its email password."]),
        MailProvider(id: "infomaniak", name: "Infomaniak", host: "mail.infomaniak.com", port: 993, domains: [],
                     passwordKind: .mailbox, oauth: nil,
                     steps: ["Enter your address and the password of that mailbox; it is not the password of your Infomaniak account."]),
        MailProvider(id: "hostpoint", name: "Hostpoint", host: "imap.mail.hostpoint.ch", port: 993, domains: [],
                     passwordKind: .mailbox, oauth: nil,
                     steps: ["Enter your address and the password of that mailbox."]),
        MailProvider(id: "fastmail", name: "Fastmail", host: "imap.fastmail.com", port: 993, domains: ["fastmail.com", "fastmail.fm"],
                     passwordKind: .app, oauth: nil,
                     steps: ["In Fastmail, open Settings → Privacy & Security → App passwords and create one with IMAP access.",
                             "Enter it here with your Fastmail address."]),
        MailProvider(id: "zoho", name: "Zoho Mail", host: "imap.zoho.eu", port: 993, domains: ["zoho.eu", "zohomail.eu", "zoho.com", "zohomail.com"],
                     passwordKind: .app, oauth: nil,
                     steps: ["In Zoho Mail, open Settings → Mail Accounts → IMAP and turn on IMAP access.",
                             "With two-factor sign-in, create an app-specific password in Zoho Accounts.",
                             "Accounts outside Europe use imap.zoho.com: choose “Other (IMAP)” for those."]),
        custom,
    ]

    public static func provider(id: String) -> MailProvider? { all.first { $0.id == id } }

    /// The provider's outgoing server; nil for "Other (IMAP)".
    public var smtp: SMTPServer? { Self.outgoing[id] }

    /// Providers that put mail sent over SMTP into Sent themselves.
    public var keepsSentCopy: Bool { ["gmail", "outlook", "yahoo", "aol"].contains(id) }

    static let outgoing: [String: SMTPServer] = [
        "icloud": SMTPServer(host: "smtp.mail.me.com", port: 587, security: .startTLS),
        "gmail": SMTPServer(host: "smtp.gmail.com", port: 465, security: .tls),
        "outlook": SMTPServer(host: "smtp.office365.com", port: 587, security: .startTLS),
        "yahoo": SMTPServer(host: "smtp.mail.yahoo.com", port: 465, security: .tls),
        "aol": SMTPServer(host: "smtp.aol.com", port: 465, security: .tls),
        "gmx": SMTPServer(host: "mail.gmx.net", port: 465, security: .tls),
        "webde": SMTPServer(host: "smtp.web.de", port: 587, security: .startTLS),
        "tonline": SMTPServer(host: "securesmtp.t-online.de", port: 465, security: .tls),
        "freenet": SMTPServer(host: "mx.freenet.de", port: 465, security: .tls),
        "mailde": SMTPServer(host: "smtp.mail.de", port: 465, security: .tls),
        "mailboxorg": SMTPServer(host: "smtp.mailbox.org", port: 465, security: .tls),
        "ionos": SMTPServer(host: "smtp.ionos.de", port: 465, security: .tls),
        "posteo": SMTPServer(host: "posteo.de", port: 465, security: .tls),
        "bluewin": SMTPServer(host: "smtpauths.bluewin.ch", port: 465, security: .tls),
        "sunrise": SMTPServer(host: "smtp.sunrise.ch", port: 587, security: .startTLS),
        "infomaniak": SMTPServer(host: "mail.infomaniak.com", port: 465, security: .tls),
        "hostpoint": SMTPServer(host: "asmtp.mail.hostpoint.ch", port: 465, security: .tls),
        "fastmail": SMTPServer(host: "smtp.fastmail.com", port: 465, security: .tls),
        "zoho": SMTPServer(host: "smtp.zoho.eu", port: 465, security: .tls),
    ]

    /// The provider an address belongs to, from its domain.
    public static func provider(forAddress address: String) -> MailProvider? {
        guard let domain = address.split(separator: "@").last.map({ $0.lowercased() }), address.contains("@") else { return nil }
        return all.first { $0.domains.contains(domain) }
    }

    /// Providers offered: those with a password sign-in, plus OAuth ones whose client ID is set.
    public static func available(configured: Set<OAuthProviderID>) -> [MailProvider] {
        all.filter { $0.supportsPassword || ($0.oauth.map(configured.contains) ?? false) }
    }

    /// A trimmed, lowercased address with one "@" and a dot in its domain.
    public static func isValidAddress(_ text: String) -> Bool {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !parts[1].hasPrefix("."), !parts[1].hasSuffix(".") else { return false }
        return !text.contains(" ")
    }

    /// Host names only, no scheme, path or spaces.
    public static func isValidHost(_ text: String) -> Bool {
        let host = text.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, host.count <= 253, host.contains(".") else { return false }
        return host.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" } && !host.hasPrefix(".") && !host.hasPrefix("-")
    }
}
