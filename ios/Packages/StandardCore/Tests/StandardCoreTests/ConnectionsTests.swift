import Foundation
import Testing
@testable import StandardCore

@Suite("Connections") struct ConnectionsTests {
    @Test func permissionsMapToStatesAndActions() {
        let granted = ConnectionItem(kind: .appleCalendar, state: .permission(.granted))
        #expect(granted.state == .connected(nil) && granted.state.label == "Connected" && granted.action == .manage)
        let asking = ConnectionItem(kind: .appleCalendar, state: .permission(.notDetermined))
        #expect(asking.state == .notConnected && asking.action == .connect)
        let refused = ConnectionItem(kind: .notifications, state: .permission(.denied))
        #expect(refused.state == .offInSettings && refused.action == .openSettingsApp && !refused.state.isConnected)
        let addOnly = ConnectionItem(kind: .appleCalendar, state: .permission(.limited, limited: "Add only"))
        #expect(addOnly.state.label == "Add only" && addOnly.state.isConnected && addOnly.action == .openSettingsApp)
        // Location has no page of its own: once allowed there is nothing to do.
        let location = ConnectionItem(kind: .location, state: .permission(.granted, connected: "While using the app"))
        #expect(location.state.label == "While using the app" && location.action == .none)
    }

    @Test func remindersCountOnceShownInThePlanner() {
        let hidden = ConnectionItem(kind: .appleReminders, state: .reminders(.granted, shownInPlanner: false))
        #expect(hidden.state == .notConnected && hidden.action == .connect)
        let shown = ConnectionItem(kind: .appleReminders, state: .reminders(.granted, shownInPlanner: true))
        #expect(shown.state == .connected("In the planner") && shown.action == .manage)
        #expect(ConnectionState.reminders(.denied, shownInPlanner: true) == .offInSettings)
        #expect(ConnectionState.reminders(.notDetermined, shownInPlanner: false) == .notConnected)
    }

    @Test func mailSubscriptionsClaudeAndICloud() {
        #expect(ConnectionState.mail(accounts: 0, failing: 0) == .notConnected)
        #expect(ConnectionState.mail(accounts: 1, failing: 0) == .connected("1 mailbox"))
        #expect(ConnectionState.mail(accounts: 3, failing: 0).label == "3 mailboxes")
        let failing = ConnectionItem(kind: .mail, state: .mail(accounts: 2, failing: 1))
        #expect(failing.state.label == "1 mailbox can't be checked" && failing.state.isConnected && failing.action == .manage)
        #expect(ConnectionState.mail(accounts: 2, failing: 2).label == "2 mailboxes can't be checked")
        // Not a permission: "not connected" opens the page where it is set up.
        #expect(ConnectionItem(kind: .mail, state: .mail(accounts: 0, failing: 0)).action == .manage)

        #expect(ConnectionState.subscriptions(0) == .notConnected)
        #expect(ConnectionState.subscriptions(1).label == "1 calendar" && ConnectionState.subscriptions(4).label == "4 calendars")

        #expect(ConnectionState.claude(.noServer, sharedModules: 5) == .notConnected)
        #expect(ConnectionState.claude(.signedOut, sharedModules: 5).label == "Signed out")
        #expect(ConnectionState.claude(.signedIn, sharedModules: 0).label == "Shares nothing yet")
        #expect(ConnectionState.claude(.signedIn, sharedModules: 1) == .connected("1 module shared"))
        #expect(ConnectionState.claude(.signedIn, sharedModules: 6).label == "6 modules shared")
        #expect(ConnectionItem(kind: .claude, state: .claude(.signedOut, sharedModules: 1)).action == .manage)

        #expect(ConnectionState.iCloud(on: true) == .connected("On") && ConnectionState.iCloud(on: false) == .notConnected)
    }

    @Test func screenTimeIsLoggedByHandAndNotCounted() {
        let item = ConnectionItem(kind: .screenTime, state: .screenTime)
        #expect(item.state.label == "You log the daily total" && !item.state.isConnected && item.action == .manage)
        let overview = ConnectionsOverview(items: [item, ConnectionItem(kind: .notifications, state: .permission(.granted))])
        #expect(overview.connectable.map(\.kind) == [.notifications])
        #expect(overview.summary == "1 of 1")
    }

    @Test func overviewOrdersGroupsAndCounts() {
        let overview = ConnectionsOverview(items: [
            ConnectionItem(kind: .claude, state: .claude(.signedIn, sharedModules: 3)),
            ConnectionItem(kind: .notifications, state: .permission(.denied)),
            ConnectionItem(kind: .appleCalendar, state: .permission(.granted)),
            ConnectionItem(kind: .screenTime, state: .screenTime),
            ConnectionItem(kind: .mail, state: .mail(accounts: 1, failing: 1)),
            ConnectionItem(kind: .calendarSubscriptions, state: .subscriptions(0)),
            // A second entry for the same kind is ignored.
            ConnectionItem(kind: .appleCalendar, state: .permission(.denied)),
        ])
        #expect(overview.items.map(\.kind) == [.appleCalendar, .calendarSubscriptions, .mail, .screenTime, .notifications, .claude])
        #expect(overview.items.first?.state == .connected(nil))
        // Apple Health and iCloud were not passed in (this install cannot use them): no section is empty.
        #expect(overview.sections.map(\.group) == [.calendars, .mail, .health, .device, .claude])
        #expect(overview.sections.allSatisfy { !$0.items.isEmpty })
        #expect(overview.sections.first { $0.group == .health }?.items.map(\.kind) == [.screenTime])
        // Calendar, mail (connected but failing) and Claude count; subscriptions and refused notifications do not.
        #expect(overview.connectedCount == 3 && overview.connectable.count == 5 && overview.summary == "3 of 5")
    }

    @Test func everyKindDescribesItself() {
        for kind in ConnectionKind.allCases {
            #expect(!kind.title.isEmpty && !kind.detail.isEmpty && !kind.symbol.isEmpty, "\(kind)")
            #expect(kind.hasPage || kind == .location, "\(kind)")
        }
        #expect(Set(ConnectionKind.allCases.map(\.group)) == Set(ConnectionGroup.allCases))
        #expect(ConnectionKind.allCases.filter(\.isPermission) == [.appleCalendar, .appleReminders, .appleHealth, .location, .notifications])
    }
}
