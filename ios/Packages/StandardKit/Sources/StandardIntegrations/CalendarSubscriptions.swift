import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Observation
import StandardCore
import StandardData

/// Fetches a calendar feed. A protocol so tests run without the network.
public protocol CalendarFeedFetching: Sendable {
    func fetch(_ url: URL) async throws -> String
}

/// HTTPS only, no cookies or cache, 20 s, at most 5 MB.
public struct URLSessionFeedFetcher: CalendarFeedFetching {
    public init() {}

    public func fetch(_ url: URL) async throws -> String {
        guard url.scheme?.lowercased() == "https" else { throw ToolWriteError(CalendarSubscriptionLink.Problem.notSecure.errorDescription ?? "") }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("text/calendar, */*;q=0.5", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ToolWriteError(http.statusCode == 404 || http.statusCode == 410
                                 ? "The calendar was not found at this link. It may have been unpublished."
                                 : "The calendar's server answered with error \(http.statusCode).")
        }
        guard data.count <= ICalendar.maxBytes else { throw ToolWriteError("The calendar is larger than 5 MB.") }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ToolWriteError("The calendar could not be read.")
        }
        return text
    }
}

/// Calendars subscribed to by link: the list (in preferences, device only), each link (in
/// the Keychain), the last copy of each feed (a file next to STANDARD's other state, so
/// entries show offline) and their entries for any window. Read only: nothing is ever
/// written back to a feed.
@MainActor
@Observable
public final class CalendarSubscriptionStore {
    public private(set) var refreshing: Set<UUID> = []
    /// Called after entries changed (added, refreshed, removed, switched on or off).
    @ObservationIgnored public var onChange: (() -> Void)?

    @ObservationIgnored private var feeds: [UUID: ICalendar] = [:]
    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let secrets: SecretStore
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let fetcher: CalendarFeedFetching
    @ObservationIgnored private let calendar: Calendar

    public init(preferences: PreferencesStore, secrets: SecretStore, directory: URL,
                fetcher: CalendarFeedFetching = URLSessionFeedFetcher(), calendar: Calendar = .current) {
        self.preferences = preferences
        self.secrets = secrets
        self.directory = directory
        self.fetcher = fetcher
        self.calendar = calendar
    }

    public var subscriptions: [CalendarSubscription] { preferences.calendarSubscriptions }

    public var hasEnabledSubscriptions: Bool { subscriptions.contains(where: \.isEnabled) }

    /// Checks the link, fetches and reads the calendar, then keeps it. Nothing is kept when
    /// any step fails.
    @discardableResult
    public func add(name: String, link: String, colorHex: String?, blocksTime: Bool, now: Date = Date()) async throws -> CalendarSubscription {
        guard subscriptions.count < CalendarSubscription.maxSubscriptions else {
            throw ToolWriteError("You can subscribe to up to \(CalendarSubscription.maxSubscriptions) calendars.")
        }
        let url = try CalendarSubscriptionLink.normalize(link)
        if let existing = subscriptions.first(where: { self.link(for: $0.id) == url }) {
            throw ToolWriteError("You already subscribe to this calendar as “\(existing.name)”.")
        }
        let text = try await fetcher.fetch(url)
        let feed = try ICalendar.parse(text, calendar: calendar)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let subscription = CalendarSubscription(name: trimmed.isEmpty ? (feed.name ?? url.host() ?? "Calendar") : trimmed,
                                                colorHex: colorHex, host: url.host() ?? "", blocksTime: blocksTime, addedAt: now,
                                                lastRefresh: now, eventCount: feed.events.count)
        secrets.set(Data(url.absoluteString.utf8), for: Self.secretKey(subscription.id))
        save(text, for: subscription.id)
        feeds[subscription.id] = feed
        preferences.calendarSubscriptions.append(subscription)
        onChange?()
        return subscription
    }

    /// Fetches one calendar again. On failure the last copy stays and the error is shown.
    public func refresh(_ id: UUID, now: Date = Date()) async {
        guard let index = subscriptions.firstIndex(where: { $0.id == id }), !refreshing.contains(id) else { return }
        guard let url = link(for: id) else {
            update(id) { $0.lastError = "The link is missing on this device. Remove the subscription and add it again." }
            return
        }
        refreshing.insert(id)
        defer { refreshing.remove(id) }
        do {
            let text = try await fetcher.fetch(url)
            let feed = try ICalendar.parse(text, calendar: calendar)
            save(text, for: id)
            feeds[id] = feed
            update(id) {
                $0.lastRefresh = now
                $0.lastError = nil
                $0.eventCount = feed.events.count
            }
            onChange?()
        } catch {
            guard subscriptions.indices.contains(index) else { return }
            update(id) {
                $0.lastRefresh = now
                $0.lastError = (error as? LocalizedError)?.errorDescription ?? (error as? ToolWriteError)?.message ?? error.localizedDescription
            }
        }
    }

    /// Refreshes calendars not fetched in the last hour (when the app becomes active).
    public func refreshStale(now: Date = Date()) async {
        for subscription in subscriptions where subscription.needsRefresh(now: now) {
            await refresh(subscription.id, now: now)
        }
    }

    /// Fetches every calendar that is switched on (pull to refresh).
    public func refreshAll(now: Date = Date()) async {
        for subscription in subscriptions where subscription.isEnabled {
            await refresh(subscription.id, now: now)
        }
    }

    /// Name, colour, on or off, blocks time. The link cannot change: add a new subscription.
    public func update(_ id: UUID, _ change: (inout CalendarSubscription) -> Void) {
        guard let index = preferences.calendarSubscriptions.firstIndex(where: { $0.id == id }) else { return }
        var subscription = preferences.calendarSubscriptions[index]
        let before = subscription
        change(&subscription)
        subscription.id = before.id
        subscription.host = before.host
        guard subscription != before else { return }
        preferences.calendarSubscriptions[index] = subscription
        if subscription.isEnabled != before.isEnabled || subscription.blocksTime != before.blocksTime
            || subscription.name != before.name || subscription.colorHex != before.colorHex {
            onChange?()
        }
    }

    /// Removes STANDARD's subscription only (its link, copy and entries in STANDARD); the
    /// calendar itself is not touched. The UI confirms first.
    public func remove(_ id: UUID) {
        preferences.calendarSubscriptions.removeAll { $0.id == id }
        secrets.set(nil, for: Self.secretKey(id))
        try? FileManager.default.removeItem(at: file(for: id))
        feeds[id] = nil
        onChange?()
    }

    /// Everything, for "Delete all data".
    public func removeAll() {
        for subscription in subscriptions { secrets.set(nil, for: Self.secretKey(subscription.id)) }
        try? FileManager.default.removeItem(at: directory)
        feeds = [:]
        preferences.calendarSubscriptions = []
    }

    /// Entries of the enabled calendars overlapping `window`.
    public func events(in window: DateInterval) -> [AgendaEvent] {
        subscriptions.filter(\.isEnabled).flatMap { subscription -> [AgendaEvent] in
            guard let feed = feed(for: subscription.id) else { return [] }
            return subscription.agendaEvents(from: feed, in: window, calendar: calendar)
        }
    }

    public func link(for id: UUID) -> URL? {
        secrets.data(for: Self.secretKey(id)).flatMap { String(data: $0, encoding: .utf8) }.flatMap(URL.init(string:))
    }

    // MARK: Private

    static func secretKey(_ id: UUID) -> String { "calendar.subscription.\(id.uuidString)" }

    private func file(for id: UUID) -> URL { directory.appending(path: "\(id.uuidString).ics") }

    private func save(_ text: String, for id: UUID) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: file(for: id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func feed(for id: UUID) -> ICalendar? {
        if let feed = feeds[id] { return feed }
        guard let data = try? Data(contentsOf: file(for: id)), let text = String(data: data, encoding: .utf8),
              let feed = try? ICalendar.parse(text, calendar: calendar) else { return nil }
        feeds[id] = feed
        return feed
    }
}

/// Apple Calendar plus the subscribed calendars, as one provider: the planner, the day
/// planner, widgets and Claude see both. Subscribed entries are read only. Entries the user
/// said do not concern them are left out here, so every reader treats their time as free.
@MainActor
public final class SubscribedCalendarProvider: CalendarProviding {
    public let base: CalendarProviding
    public let subscriptions: CalendarSubscriptionStore
    /// The user's "does not concern me" choices (set by AppModel).
    public var dismissals: () -> EventDismissals = { EventDismissals() }

    public init(base: CalendarProviding, subscriptions: CalendarSubscriptionStore) {
        self.base = base
        self.subscriptions = subscriptions
    }

    public var access: CalendarAccess { base.access }
    public var providesEvents: Bool { base.providesEvents || subscriptions.hasEnabledSubscriptions }
    public func requestAccess() async -> CalendarAccess { await base.requestAccess() }
    public func calendars() -> [CalendarInfo] { base.calendars() }
    public func refreshSources() { base.refreshSources() }

    public func events(in range: DateInterval) -> [AgendaEvent] {
        dismissals().partition(allEvents(in: range)).kept
    }

    /// Every entry, including the ones the user dismissed.
    public func allEvents(in range: DateInterval) -> [AgendaEvent] {
        (base.events(in: range) + subscriptions.events(in: range)).sorted { $0.start < $1.start }
    }

    /// Only the entries the user dismissed (shown so they can be brought back).
    public func dismissedEvents(in range: DateInterval) -> [AgendaEvent] {
        dismissals().partition(allEvents(in: range)).dismissed
    }

    public func containsEvent(externalID: String) -> Bool {
        if CalendarSubscription.isSubscriptionEventID(externalID) {
            let now = Date()
            let window = DateInterval(start: now.addingTimeInterval(-30 * 86_400), end: now.addingTimeInterval(120 * 86_400))
            return subscriptions.events(in: window).contains { $0.id == externalID }
        }
        return base.containsEvent(externalID: externalID)
    }

    public func createEvent(_ draft: EventDraft, calendarID: String?) throws -> AgendaEvent {
        try base.createEvent(draft, calendarID: calendarID)
    }

    public func updateEvent(externalID: String, patch: EventPatch) throws {
        if CalendarSubscription.isSubscriptionEventID(externalID) {
            throw ToolWriteError("This entry is from a subscribed calendar, which is read only. Change it where the calendar is published.")
        }
        try base.updateEvent(externalID: externalID, patch: patch)
    }
}
