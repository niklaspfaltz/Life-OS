import Foundation
import XCTest
import StandardCore
import StandardData
import StandardIntegrations

/// Calendars subscribed to by link: the link goes to the secret store, a failed add keeps
/// nothing, a failed refresh keeps the last copy, removing cleans up, and entries are read
/// only through the combined provider.
final class CalendarSubscriptionStoreTests: XCTestCase {
    private var suiteName: String!
    private var directory: URL!

    override func setUp() {
        suiteName = "standard.tests.subscriptions.\(UUID().uuidString)"
        directory = FileManager.default.temporaryDirectory.appending(path: "subscriptions-\(UUID().uuidString)")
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
        var keys: [String] { lock.withLock { Array(values.keys) } }
    }

    private final class StubFetcher: CalendarFeedFetching, @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<String, Error>
        private(set) var requested: [URL] = []
        init(_ result: Result<String, Error>) { self.result = result }
        func set(_ result: Result<String, Error>) { lock.withLock { self.result = result } }
        func fetch(_ url: URL) async throws -> String {
            try lock.withLock {
                requested.append(url)
                return try result.get()
            }
        }
    }

    private let feed = """
    BEGIN:VCALENDAR\r
    VERSION:2.0\r
    X-WR-CALNAME:Feiertage\r
    BEGIN:VEVENT\r
    UID:pfingsten\r
    SUMMARY:Pfingstmontag\r
    DTSTART;VALUE=DATE:20260525\r
    END:VEVENT\r
    END:VCALENDAR\r

    """

    private var may25: DateInterval {
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 5, day: 25))!
        return DateInterval(start: start, duration: 86_400)
    }

    @MainActor
    private func makeStore(_ fetcher: StubFetcher, secrets: MemorySecrets) throws -> (CalendarSubscriptionStore, PreferencesStore) {
        let preferences = PreferencesStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
        let store = CalendarSubscriptionStore(preferences: preferences, secrets: secrets, directory: directory, fetcher: fetcher)
        return (store, preferences)
    }

    @MainActor
    func testAddKeepsTheLinkInTheSecretStoreOnly() async throws {
        let secrets = MemorySecrets()
        let fetcher = StubFetcher(.success(feed))
        let (store, preferences) = try makeStore(fetcher, secrets: secrets)
        var changes = 0
        store.onChange = { changes += 1 }

        let link = "webcal://example.org/private-abc123/basic.ics"
        let subscription = try await store.add(name: "", link: link, colorHex: nil, blocksTime: false)

        XCTAssertEqual(fetcher.requested.map(\.absoluteString), ["https://example.org/private-abc123/basic.ics"])
        XCTAssertEqual(subscription.name, "Feiertage", "The feed's own name when none is given")
        XCTAssertEqual(subscription.host, "example.org")
        XCTAssertEqual(subscription.eventCount, 1)
        XCTAssertEqual(store.link(for: subscription.id)?.absoluteString, "https://example.org/private-abc123/basic.ics")
        XCTAssertEqual(secrets.keys.count, 1)
        XCTAssertEqual(changes, 1)

        let stored = try XCTUnwrap(UserDefaults(suiteName: suiteName)).dictionaryRepresentation()
            .values.compactMap { $0 as? Data }.map { String(decoding: $0, as: UTF8.self) }.joined()
        XCTAssertFalse(stored.contains("private-abc123"), "The secret link never reaches preferences")
        XCTAssertEqual(preferences.calendarSubscriptions.map(\.id), [subscription.id])

        let event = try XCTUnwrap(store.events(in: may25).first)
        XCTAssertEqual(event.title, "Pfingstmontag")
        XCTAssertFalse(event.isEditable)
        XCTAssertEqual(event.showsAsFree, true, "Does not block time when switched off")
    }

    @MainActor
    func testFailedAddKeepsNothing() async throws {
        let secrets = MemorySecrets()
        let (store, _) = try makeStore(StubFetcher(.success("<html>Sign in</html>")), secrets: secrets)

        do {
            _ = try await store.add(name: "Team", link: "https://example.org/a.ics", colorHex: nil, blocksTime: true)
            XCTFail("A page that is not a calendar must be refused")
        } catch {}
        do {
            _ = try await store.add(name: "Team", link: "http://example.org/a.ics", colorHex: nil, blocksTime: true)
            XCTFail("Plain http must be refused")
        } catch {}

        XCTAssertTrue(store.subscriptions.isEmpty)
        XCTAssertTrue(secrets.keys.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path()), "No copy is written before the feed is read")
    }

    @MainActor
    func testFailedRefreshKeepsTheLastCopyAndShowsTheError() async throws {
        let secrets = MemorySecrets()
        let fetcher = StubFetcher(.success(feed))
        let (store, preferences) = try makeStore(fetcher, secrets: secrets)
        let subscription = try await store.add(name: "Holidays", link: "https://example.org/a.ics", colorHex: nil, blocksTime: true)

        fetcher.set(.failure(ToolWriteError("The calendar's server answered with error 500.")))
        await store.refresh(subscription.id)

        let after = try XCTUnwrap(store.subscriptions.first)
        XCTAssertEqual(after.lastError, "The calendar's server answered with error 500.")
        XCTAssertEqual(store.events(in: may25).count, 1, "The last copy stays")

        // A fresh store (next launch) reads the kept copy from disk.
        let reopened = CalendarSubscriptionStore(preferences: preferences, secrets: secrets, directory: directory, fetcher: fetcher)
        XCTAssertEqual(reopened.events(in: may25).map(\.title), ["Pfingstmontag"])

        fetcher.set(.success(feed))
        await store.refresh(subscription.id)
        XCTAssertNil(store.subscriptions.first?.lastError)
    }

    @MainActor
    func testSwitchingOffAndRemoving() async throws {
        let secrets = MemorySecrets()
        let (store, _) = try makeStore(StubFetcher(.success(feed)), secrets: secrets)
        let subscription = try await store.add(name: "Holidays", link: "https://example.org/a.ics", colorHex: nil, blocksTime: true)

        do {
            _ = try await store.add(name: "Again", link: "webcal://example.org/a.ics", colorHex: nil, blocksTime: true)
            XCTFail("The same calendar must not be added twice")
        } catch {}
        XCTAssertEqual(store.subscriptions.count, 1)

        store.update(subscription.id) { $0.isEnabled = false }
        XCTAssertTrue(store.events(in: may25).isEmpty)
        XCTAssertFalse(store.hasEnabledSubscriptions)

        store.update(subscription.id) { $0.isEnabled = true }
        store.remove(subscription.id)
        XCTAssertTrue(store.subscriptions.isEmpty)
        XCTAssertTrue(secrets.keys.isEmpty)
        XCTAssertTrue(store.events(in: may25).isEmpty)
    }

    @MainActor
    func testCombinedProviderShowsEntriesButRefusesChanges() async throws {
        let (store, _) = try makeStore(StubFetcher(.success(feed)), secrets: MemorySecrets())
        let provider = SubscribedCalendarProvider(base: UnavailableCalendar(), subscriptions: store)
        XCTAssertFalse(provider.providesEvents)

        _ = try await store.add(name: "Holidays", link: "https://example.org/a.ics", colorHex: nil, blocksTime: true)
        XCTAssertTrue(provider.providesEvents, "Subscriptions count even without Apple Calendar access")
        let event = try XCTUnwrap(provider.events(in: may25).first)
        XCTAssertThrowsError(try provider.updateEvent(externalID: event.id, patch: EventPatch(id: event.id, title: "Moved")))
    }
}
