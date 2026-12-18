import Foundation

/// The kinds of entities STANDARD knows about. Used for cross-module links,
/// deep links, the Claude bridge and the audit log.
public enum EntityKind: String, Codable, CaseIterable, Sendable {
    case task
    case subtask
    case taskList = "task_list"
    case event
    case externalEvent = "external_event"
    case dailyPlan = "daily_plan"
    case timeBlock = "time_block"
    case habit
    case journalEntry = "journal_entry"
    case collectionItem = "collection_item"
    case collection
    case note
    case goal
    case milestone
    case focusSession = "focus_session"
    /// A module the user or Claude defined (see `CustomModuleDefinition`).
    case customModule = "custom_module"
    case customEntry = "custom_entry"
    /// Bridge-only: one day of Apple Health aggregates (id = day key).
    case healthDay = "health_day"
    /// Bridge-only: a weekly or monthly insights summary (id = "week:2026-06-08" / "month:2026-06").
    case periodSummary = "period_summary"
    /// Bridge-only: the app's look and layout (id = "current").
    case appLayout = "app_layout"
    /// Bridge-only: one day as the day planner sees it (id = day key).
    case dayContext = "day_context"
    /// Bridge-only: the user's day-planning preferences (id = "current").
    case planningProfile = "planning_profile"
    /// One thing the user did in their free time on one day, and for how long.
    case freeTimeEntry = "free_time_entry"
    /// Bridge-only: which free-time activities count as productive (id = "current").
    case freeTimeProfile = "free_time_profile"
    /// Bridge-only: how one day's active hours split into calendar, focus and free time
    /// (id = day key), as Life OS worked it out.
    case freeTimeDay = "free_time_day"
    /// Bridge-only: a mailbox the user connected (id = its UUID), only with Claude's Mail access.
    case mailMailbox = "mail_mailbox"
    /// Bridge-only: a mail that waits for the user's reply: sender, subject and time, never its text
    /// (id = `MailWaitingMessage.id`).
    case mailWaiting = "mail_waiting"
    /// Bridge-only: a draft Claude wrote that the user has not sent yet (id = its UUID).
    case mailDraft = "mail_draft"
}

/// A stable, CloudKit-friendly reference to any entity: `"<kind>:<uuid>"`.
public struct EntityRef: Hashable, Codable, Sendable, CustomStringConvertible {
    public let kind: EntityKind
    public let id: UUID

    public init(kind: EntityKind, id: UUID) {
        self.kind = kind
        self.id = id
    }

    /// Parses `"task:2F1C…"`. Returns nil for malformed input.
    public init?(string: String) {
        guard let separator = string.firstIndex(of: ":") else { return nil }
        let kindPart = String(string[..<separator])
        let idPart = String(string[string.index(after: separator)...])
        guard let kind = EntityKind(rawValue: kindPart), let id = UUID(uuidString: idPart) else { return nil }
        self.init(kind: kind, id: id)
    }

    public var stringValue: String { "\(kind.rawValue):\(id.uuidString)" }
    public var description: String { stringValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = EntityRef(string: raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid entity reference: \(raw)")
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(stringValue)
    }

    /// Decodes a list of stored reference strings, silently dropping malformed ones
    /// (e.g. links to entity kinds introduced by a newer app version).
    public static func parseList(_ strings: [String]) -> [EntityRef] {
        strings.compactMap(EntityRef.init(string:))
    }
}
