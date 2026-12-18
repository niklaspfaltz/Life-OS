import Foundation
import XCTest
import StandardCore
import StandardShared

/// Links from widgets, notifications, Shortcuts and the standby settings: each one parses
/// back to itself, and standby links accept any capitalisation and unknown pages.
final class DeepLinkTests: XCTestCase {
    func testStandbyLinks() throws {
        XCTAssertEqual(DeepLink(url: try XCTUnwrap(URL(string: "standard://standby"))), .standby(page: nil))
        XCTAssertEqual(DeepLink(url: try XCTUnwrap(URL(string: "standard://standby/weather"))), .standby(page: .weather))
        XCTAssertEqual(DeepLink(url: try XCTUnwrap(URL(string: "standard://Standby/FlipClock"))), .standby(page: .flipClock))
        XCTAssertEqual(DeepLink(url: try XCTUnwrap(URL(string: "standard://standby/hologram"))), .standby(page: nil))
        XCTAssertEqual(DeepLink.standby(page: .prayer).url.absoluteString, "standard://standby/prayer")
        XCTAssertEqual(DeepLink.standby(page: nil).url.absoluteString, "standard://standby")
    }

    func testConnectRequestUsesOnlyAnOpaqueID() throws {
        let id = String(repeating: "aB_9-", count: 6) + "cd"
        let link = DeepLink.claudeConnect(id)
        XCTAssertEqual(DeepLink(url: link.url), link)
        for query in ["", "request=short", "request=\(id)&request=\(id)", "request=\(id)&server=other",
                      "request=" + String(repeating: "%2F", count: 32)] {
            XCTAssertNil(DeepLink(url: try XCTUnwrap(URL(string: "standard://claude/connect?\(query)"))))
        }
    }

    func testEveryLinkRoundTrips() {
        let links: [DeepLink] = [
            .module(.tasks), .task(UUID()), .newTask, .newJournalEntry, .startFocus(minutes: 25), .startFocus(minutes: nil),
            .habit(UUID()), .collectionItem(UUID()), .claudeRequests, .dayPlanner, .journal(.morning), .journal(.evening),
            .prayer, .photoOfDay, .mindfulPause(app: "Instagram"), .standby(page: nil), .cleanUp,
        ] + StandbyPage.allCases.map { DeepLink.standby(page: $0) }
        for link in links {
            XCTAssertEqual(DeepLink(url: link.url), link, link.url.absoluteString)
        }
    }
}
