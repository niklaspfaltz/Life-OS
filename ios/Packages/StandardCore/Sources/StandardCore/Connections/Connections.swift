import Foundation

/// Something Life OS can connect to, listed in Settings → Connections with its state and what a
/// tap does. The app passes in only what this install can use, so nothing is offered that cannot
/// work.
public enum ConnectionKind: String, CaseIterable, Sendable, Identifiable {
    case appleCalendar, calendarSubscriptions, appleReminders
    case mail
    case appleHealth, screenTime
    case location, notifications, iCloud
    case claude

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appleCalendar: "Apple Calendar"
        case .calendarSubscriptions: "Calendar subscriptions"
        case .appleReminders: "Apple Reminders"
        case .mail: "Mail"
        case .appleHealth: "Apple Health"
        case .screenTime: "Screen Time"
        case .location: "Location"
        case .notifications: "Notifications"
        case .iCloud: "iCloud sync"
        case .claude: "Claude"
        }
    }

    /// What the connection brings, in one line.
    public var detail: String {
        switch self {
        case .appleCalendar: "Google, Outlook, Exchange, iCloud and other accounts on this iPhone, in the planner."
        case .calendarSubscriptions: "Read-only calendars from a link, such as school, sports or holidays."
        case .appleReminders: "Open reminders in the planner."
        case .mail: "Mail that waits for your reply, on Home."
        case .appleHealth: "Sleep, activity and workouts in Health, Home and Insights."
        case .screenTime: "A daily goal, mindful pauses and phone-free times."
        case .location: "Weather, nearby stops and directions, only while you use the app."
        case .notifications: "Reminders for tasks, habits, routines and focus."
        case .iCloud: "Your data on all your devices."
        case .claude: "Your own Claude reads what you share and proposes changes you approve."
        }
    }

    public var symbol: String {
        switch self {
        case .appleCalendar: "calendar"
        case .calendarSubscriptions: "calendar.badge.plus"
        case .appleReminders: "checklist"
        case .mail: "envelope"
        case .appleHealth: "heart"
        case .screenTime: "hourglass"
        case .location: "location"
        case .notifications: "bell"
        case .iCloud: "icloud"
        case .claude: "sparkle"
        }
    }

    public var group: ConnectionGroup {
        switch self {
        case .appleCalendar, .calendarSubscriptions, .appleReminders: .calendars
        case .mail: .mail
        case .appleHealth, .screenTime: .health
        case .location, .notifications, .iCloud: .device
        case .claude: .claude
        }
    }

    /// Whether iOS asks the user. The app can ask once; after a no only the Settings app can
    /// change it.
    public var isPermission: Bool {
        switch self {
        case .appleCalendar, .appleReminders, .appleHealth, .location, .notifications: true
        case .calendarSubscriptions, .mail, .screenTime, .iCloud, .claude: false
        }
    }

    /// Whether Life OS has a page that manages it.
    public var hasPage: Bool { self != .location }
}

public enum ConnectionGroup: String, CaseIterable, Sendable, Identifiable {
    case calendars, mail, health, device, claude

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .calendars: "Calendars & reminders"
        case .mail: "Mail"
        case .health: "Health & screen time"
        case .device: "This iPhone"
        case .claude: "Claude"
        }
    }
}

/// What iOS answered when asked for a permission, reduced to what the list needs.
public enum PermissionStatus: Sendable, Equatable {
    case notDetermined, denied, granted
    /// Some access but not what Life OS needs, such as Calendar "add only".
    case limited
}

/// How Life OS reaches the user's server, for the Claude connection.
public enum ClaudeLink: Sendable, Equatable {
    case noServer, signedOut, signedIn
}

public enum ConnectionState: Hashable, Sendable {
    /// Working, with an optional summary such as "2 mailboxes".
    case connected(String?)
    /// Not connected yet; connecting starts here.
    case notConnected
    /// Connected, but something needs the user, such as a mailbox that cannot be checked.
    case attention(String)
    /// Refused in the Settings app, the only place to allow it again.
    case offInSettings
    /// Nothing to connect: the user enters it.
    case manual(String)

    public var isConnected: Bool {
        switch self {
        case .connected, .attention: true
        case .notConnected, .offInSettings, .manual: false
        }
    }

    public var label: String {
        switch self {
        case .connected(let summary): summary ?? "Connected"
        case .notConnected: "Not connected"
        case .attention(let message): message
        case .offInSettings: "Off in the Settings app"
        case .manual(let text): text
        }
    }

    /// A permission as iOS reports it.
    public static func permission(_ status: PermissionStatus, connected: String? = nil, limited: String = "Limited access") -> ConnectionState {
        switch status {
        case .granted: .connected(connected)
        case .notDetermined: .notConnected
        case .denied: .offInSettings
        case .limited: .attention(limited)
        }
    }

    /// Apple Reminders count as connected once they show in the planner.
    public static func reminders(_ status: PermissionStatus, shownInPlanner: Bool) -> ConnectionState {
        status == .granted && !shownInPlanner ? .notConnected : permission(status, connected: "In the planner")
    }

    public static func mail(accounts: Int, failing: Int) -> ConnectionState {
        guard accounts > 0 else { return .notConnected }
        if failing > 0 {
            return .attention(failing == 1 ? "1 mailbox can't be checked" : "\(failing) mailboxes can't be checked")
        }
        return .connected(accounts == 1 ? "1 mailbox" : "\(accounts) mailboxes")
    }

    public static func subscriptions(_ count: Int) -> ConnectionState {
        count == 0 ? .notConnected : .connected(count == 1 ? "1 calendar" : "\(count) calendars")
    }

    public static func claude(_ link: ClaudeLink, sharedModules: Int) -> ConnectionState {
        switch link {
        case .noServer: .notConnected
        case .signedOut: .attention("Signed out")
        case .signedIn:
            sharedModules == 0 ? .attention("Shares nothing yet")
                : .connected(sharedModules == 1 ? "1 module shared" : "\(sharedModules) modules shared")
        }
    }

    public static func iCloud(on: Bool) -> ConnectionState { on ? .connected("On") : .notConnected }

    /// iOS gives Screen Time totals to apps only with Apple's Family Controls permission, so the
    /// user logs the total.
    public static let screenTime = ConnectionState.manual("You log the daily total")
}

/// What tapping a connection does.
public enum ConnectionAction: Hashable, Sendable {
    /// Ask iOS for permission, or turn the connection on.
    case connect
    /// Open the Settings app: only iOS can change a refusal.
    case openSettingsApp
    /// Open the page in Life OS that manages it.
    case manage
    /// Nothing to do.
    case none
}

public struct ConnectionItem: Hashable, Sendable, Identifiable {
    public let kind: ConnectionKind
    public let state: ConnectionState

    public init(kind: ConnectionKind, state: ConnectionState) {
        self.kind = kind
        self.state = state
    }

    public var id: ConnectionKind { kind }

    public var action: ConnectionAction {
        switch state {
        case .offInSettings: .openSettingsApp
        case .attention: kind.isPermission ? .openSettingsApp : .manage
        case .notConnected: kind.isPermission ? .connect : .manage
        case .connected, .manual: kind.hasPage ? .manage : .none
        }
    }
}

/// The connections of one group, in order.
public struct ConnectionSection: Sendable, Identifiable {
    public let group: ConnectionGroup
    public let items: [ConnectionItem]
    public var id: ConnectionGroup { group }
}

/// The connections of this install, grouped and counted.
public struct ConnectionsOverview: Sendable {
    /// In the order of `ConnectionKind`, one per kind.
    public let items: [ConnectionItem]

    public init(items: [ConnectionItem]) {
        var seen = Set<ConnectionKind>()
        let order = Dictionary(uniqueKeysWithValues: ConnectionKind.allCases.enumerated().map { ($1, $0) })
        self.items = items.filter { seen.insert($0.kind).inserted }.sorted { order[$0.kind]! < order[$1.kind]! }
    }

    public var sections: [ConnectionSection] {
        ConnectionGroup.allCases.compactMap { group in
            let items = items.filter { $0.kind.group == group }
            return items.isEmpty ? nil : ConnectionSection(group: group, items: items)
        }
    }

    /// Connections that can be connected; the ones the user enters by hand are not counted.
    public var connectable: [ConnectionItem] {
        items.filter { if case .manual = $0.state { false } else { true } }
    }

    public var connectedCount: Int { connectable.filter(\.state.isConnected).count }

    public var summary: String { "\(connectedCount) of \(connectable.count)" }
}
