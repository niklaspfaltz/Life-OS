import Foundation

/// A calendar the user subscribed to by link (an `.ics` or `webcal://` address). STANDARD
/// fetches it read only and shows its entries next to Apple Calendar's; it never writes
/// back. The link itself may contain a secret (Google's "secret address"), so it is kept
/// in the Keychain on the device, not here.
public struct CalendarSubscription: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var colorHex: String?
    /// Shown in lists; the full link stays in the Keychain.
    public var host: String
    public var isEnabled: Bool
    /// Entries block time in the day planner. Off for holiday or sports feeds that are
    /// only for information.
    public var blocksTime: Bool
    public var addedAt: Date
    public var lastRefresh: Date?
    public var lastError: String?
    public var eventCount: Int

    public init(id: UUID = UUID(), name: String, colorHex: String? = nil, host: String, isEnabled: Bool = true,
                blocksTime: Bool = true, addedAt: Date = Date(), lastRefresh: Date? = nil, lastError: String? = nil,
                eventCount: Int = 0) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.host = host
        self.isEnabled = isEnabled
        self.blocksTime = blocksTime
        self.addedAt = addedAt
        self.lastRefresh = lastRefresh
        self.lastError = lastError
        self.eventCount = eventCount
    }

    /// Feeds are fetched again after an hour, when the app becomes active.
    public static let refreshInterval: TimeInterval = 3_600
    public static let maxSubscriptions = 20

    public func needsRefresh(now: Date) -> Bool {
        guard isEnabled else { return false }
        guard let lastRefresh else { return true }
        return now.timeIntervalSince(lastRefresh) >= Self.refreshInterval
    }

    /// Entries for the planner, the day planner and Claude (as external, read-only entries).
    public func agendaEvents(from feed: ICalendar, in window: DateInterval, calendar: Calendar) -> [AgendaEvent] {
        feed.occurrences(in: window, calendar: calendar).map { occurrence in
            let event = occurrence.event
            return AgendaEvent(id: Self.eventID(subscription: id, uid: event.uid, start: occurrence.start),
                               title: event.summary, start: occurrence.start, end: occurrence.end, isAllDay: event.isAllDay,
                               location: event.location, notes: event.notes, calendarName: name, colorHex: colorHex,
                               source: .apple, isEditable: false, isRecurring: event.recurrence != nil,
                               showsAsFree: !blocksTime || event.isTransparent,
                               seriesID: event.recurrence == nil ? nil
                                   : "ics-series-" + SHA256Digest.hex(id.uuidString + "|" + event.uid).prefix(32))
        }
    }

    /// Stable per occurrence, distinct from Apple Calendar ids (`ek-…`).
    public static func eventID(subscription: UUID, uid: String, start: Date) -> String {
        let utc = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        return "ics-" + SHA256Digest.hex(subscription.uuidString + "|" + uid + "|" + ISODate.format(start, timeZone: utc)).prefix(32)
    }

    public static func isSubscriptionEventID(_ id: String) -> Bool { id.hasPrefix("ics-") }
}

/// Checks and normalizes a subscription link the user pasted.
public enum CalendarSubscriptionLink {
    public enum Problem: Error, Equatable, LocalizedError {
        case empty, notALink, notSecure, hasPassword

        public var errorDescription: String? {
            switch self {
            case .empty: "Paste the calendar's link."
            case .notALink: "This is not a link. Calendar links start with https:// or webcal://."
            case .notSecure: "Only secure links (https or webcal) are supported, so your calendar is not sent unencrypted."
            case .hasPassword: "Links with a user name or password are not supported. Use the calendar's secret or public address instead."
            }
        }
    }

    /// `webcal://` and `webcals://` become `https://`; plain `http://` is refused.
    public static func normalize(_ text: String) throws -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Problem.empty }
        guard var components = URLComponents(string: trimmed), let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty else { throw Problem.notALink }
        switch scheme {
        case "https", "webcal", "webcals": components.scheme = "https"
        case "http": throw Problem.notSecure
        default: throw Problem.notALink
        }
        guard components.user == nil, components.password == nil else { throw Problem.hasPassword }
        guard let url = components.url else { throw Problem.notALink }
        return url
    }
}

/// Where calendars come from and how to connect each: accounts added in the iOS Settings
/// app reach STANDARD through Apple Calendar (read and write, with confirmation); a link
/// can be subscribed to in STANDARD (read only).
public struct CalendarProviderGuide: Identifiable, Hashable, Sendable {
    public enum Method: String, Hashable, Sendable {
        /// Settings app → Apps → Calendar → Calendar Accounts → Add Account.
        case iosAccount
        /// Settings app → Add Account → Other → Add CalDAV Account.
        case caldav
        /// A link pasted into STANDARD → Planner & calendars → Subscriptions.
        case subscription
    }

    public let id: String
    public let name: String
    public let methods: [Method]
    public let steps: [String]
    public let note: String?

    public static let accountPath = "Settings app → Apps → Calendar → Calendar Accounts → Add Account"

    public static let all: [CalendarProviderGuide] = [
        CalendarProviderGuide(id: "icloud", name: "iCloud", methods: [.iosAccount],
                              steps: ["Your iCloud calendars are already in Apple Calendar when you are signed in to iCloud.",
                                      "Check the Calendars switch in Settings app → your name → iCloud."],
                              note: "A shared public iCloud calendar link can also be subscribed to below."),
        CalendarProviderGuide(id: "google", name: "Google Calendar", methods: [.iosAccount, .subscription],
                              steps: [accountPath + " → Google, then sign in and turn on Calendars.",
                                      "Read only instead: in Google Calendar on the web, open Settings → your calendar → Integrate calendar, copy “Secret address in iCal format” and add it as a subscription."],
                              note: "Keep the secret address private: anyone with it can read the calendar."),
        CalendarProviderGuide(id: "microsoft", name: "Outlook.com and Microsoft 365", methods: [.iosAccount, .subscription],
                              steps: [accountPath + " → Microsoft Exchange (work or school) or Outlook.com, then sign in.",
                                      "Read only instead: in Outlook on the web, open Settings → Calendar → Shared calendars → Publish a calendar, and copy the ICS link."],
                              note: "Some work accounts need your company's approval for iPhone access."),
        CalendarProviderGuide(id: "exchange", name: "Exchange (work)", methods: [.iosAccount],
                              steps: [accountPath + " → Microsoft Exchange, then your work email. Your IT team can tell you the server if it is not found."],
                              note: nil),
        CalendarProviderGuide(id: "yahoo", name: "Yahoo", methods: [.iosAccount],
                              steps: [accountPath + " → Yahoo, then sign in and turn on Calendars."],
                              note: nil),
        CalendarProviderGuide(id: "aol", name: "AOL", methods: [.iosAccount],
                              steps: [accountPath + " → AOL, then sign in and turn on Calendars."],
                              note: nil),
        CalendarProviderGuide(id: "gmx", name: "GMX, WEB.DE and T-Online", methods: [.caldav],
                              steps: [accountPath + " → Other → Add CalDAV Account.",
                                      "Enter the CalDAV server from your provider's help pages, your email address and password (an app password if you use two-step login)."],
                              note: "CalDAV may need to be turned on in your mailbox settings first."),
        CalendarProviderGuide(id: "mailbox", name: "mailbox.org", methods: [.caldav],
                              steps: [accountPath + " → Other → Add CalDAV Account.", "Server: dav.mailbox.org, then your email address and password."],
                              note: nil),
        CalendarProviderGuide(id: "posteo", name: "Posteo", methods: [.caldav],
                              steps: [accountPath + " → Other → Add CalDAV Account.", "Server: posteo.de:8443, then your Posteo address and password."],
                              note: nil),
        CalendarProviderGuide(id: "fastmail", name: "Fastmail", methods: [.caldav],
                              steps: [accountPath + " → Other → Add CalDAV Account.", "Server: caldav.fastmail.com, your Fastmail address and an app password."],
                              note: nil),
        CalendarProviderGuide(id: "nextcloud", name: "Nextcloud", methods: [.caldav],
                              steps: [accountPath + " → Other → Add CalDAV Account.", "Server: your Nextcloud address followed by /remote.php/dav, then an app password."],
                              note: nil),
        CalendarProviderGuide(id: "proton", name: "Proton Calendar", methods: [.subscription],
                              steps: ["In Proton Calendar, open Settings → Calendars → Share → Share with anyone, create a link and copy it.",
                                      "Add the link as a subscription."],
                              note: "Proton has no CalDAV, so its calendar is read only in STANDARD."),
        CalendarProviderGuide(id: "other", name: "School, sports, holidays and other links", methods: [.subscription],
                              steps: ["Copy the calendar's link (it usually ends in .ics or starts with webcal://).",
                                      "Add it as a subscription. Turn off “Blocks time” for calendars that are only for information."],
                              note: nil),
    ]
}
