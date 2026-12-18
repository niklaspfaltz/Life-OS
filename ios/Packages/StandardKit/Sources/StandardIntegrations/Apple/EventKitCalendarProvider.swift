import CoreGraphics
import EventKit
import Foundation
import StandardCore
import StandardData

/// Apple Calendar through EventKit. Events are read live, never copied into STANDARD's store,
/// and only changed after the user confirmed (callers enforce that; see ToolWriteApplier and
/// the planner's editors).
@MainActor
public final class EventKitCalendarProvider: CalendarProviding, AppleRemindersProviding {
    private let store = EKEventStore()
    private let preferences: PreferencesStore
    /// External id → (event identifier, occurrence date) for occurrences seen recently, so a
    /// change requested by id can be found again.
    private var known: [String: (identifier: String, occurrence: Date)] = [:]
    private var changeObserver: NSObjectProtocol?
    /// Called when Apple Calendar changed outside STANDARD.
    public var onChange: (() -> Void)?

    public init(preferences: PreferencesStore) {
        self.preferences = preferences
        changeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.known = [:]
                self?.onChange?()
            }
        }
    }

    public var access: CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .writeOnly: .writeOnly
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    public func requestAccess() async -> CalendarAccess {
        do {
            _ = try await store.requestFullAccessToEvents()
        } catch {
            return access
        }
        store.reset()
        return access
    }

    public func refreshSources() {
        guard access.canRead else { return }
        known = [:]
        store.refreshSourcesIfNecessary()
    }

    public func calendars() -> [CalendarInfo] {
        guard access.canRead else { return [] }
        return store.calendars(for: .event)
            .map { CalendarInfo(id: $0.calendarIdentifier, title: $0.title, colorHex: Self.hex($0.cgColor),
                                sourceTitle: $0.source?.title ?? "", allowsModifications: $0.allowsContentModifications) }
            .sorted { ($0.sourceTitle, $0.title) < ($1.sourceTitle, $1.title) }
    }

    public func events(in range: DateInterval) -> [AgendaEvent] {
        guard access.canRead else { return [] }
        let hidden = preferences.planner.hiddenCalendarIDs
        let visible = store.calendars(for: .event).filter { !hidden.contains($0.calendarIdentifier) }
        guard !visible.isEmpty else { return [] }
        let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: visible)
        return store.events(matching: predicate).map(agendaEvent).sorted { $0.start < $1.start }
    }

    public func containsEvent(externalID: String) -> Bool {
        if known[externalID] != nil { return true }
        // Not seen yet: look through the window Claude can see (30 days back, 120 ahead).
        let now = Date()
        let window = DateInterval(start: now.addingTimeInterval(-30 * 86_400), end: now.addingTimeInterval(120 * 86_400))
        _ = events(in: window)
        return known[externalID] != nil
    }

    public func createEvent(_ draft: EventDraft, calendarID: String?) throws -> AgendaEvent {
        guard access.canRead || access == .writeOnly else { throw ToolWriteError("Apple Calendar is not connected.") }
        let event = EKEvent(eventStore: store)
        event.title = draft.title
        event.startDate = draft.start
        event.endDate = draft.end
        event.isAllDay = draft.isAllDay
        event.location = draft.location
        event.notes = draft.notes
        let chosen = calendarID.flatMap { store.calendar(withIdentifier: $0) }
        guard let target = (chosen?.allowsContentModifications == true ? chosen : nil) ?? store.defaultCalendarForNewEvents else {
            throw ToolWriteError("No Apple calendar accepts new events.")
        }
        event.calendar = target
        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            throw ToolWriteError("Apple Calendar did not save the event: \(error.localizedDescription)")
        }
        return agendaEvent(event)
    }

    public func updateEvent(externalID: String, patch: EventPatch) throws {
        guard containsEvent(externalID: externalID), let ref = known[externalID], let event = occurrence(ref) else {
            throw ToolWriteError("Event not found in Apple Calendar.")
        }
        guard event.calendar.allowsContentModifications else { throw ToolWriteError("This calendar is read-only.") }
        if let title = patch.title { event.title = title }
        if let location = patch.location { event.location = location.isEmpty ? nil : location }
        if let notes = patch.notes { event.notes = notes.isEmpty ? nil : notes }
        if let start = patch.start {
            let duration = event.endDate.timeIntervalSince(event.startDate)
            event.startDate = start
            if patch.end == nil { event.endDate = start.addingTimeInterval(duration) }
        }
        if let end = patch.end { event.endDate = end }
        guard event.endDate >= event.startDate else { throw ToolWriteError("end must not be before start.") }
        do {
            // Only this occurrence; a series is never rewritten from STANDARD.
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            throw ToolWriteError("Apple Calendar did not save the change: \(error.localizedDescription)")
        }
        known = [:]
    }

    // MARK: Private

    private func agendaEvent(_ event: EKEvent) -> AgendaEvent {
        let identifier = event.eventIdentifier ?? event.calendarItemIdentifier
        let occurrence = event.occurrenceDate ?? event.startDate ?? Date()
        let id = BridgePayloadBuilder.externalEventID(eventIdentifier: identifier, occurrenceStart: occurrence)
        known[id] = (identifier, occurrence)
        return AgendaEvent(id: id, title: event.title ?? "Untitled", start: event.startDate, end: event.endDate,
                           isAllDay: event.isAllDay, location: event.location, notes: event.notes,
                           calendarName: event.calendar?.title, colorHex: Self.hex(event.calendar?.cgColor), source: .apple,
                           isEditable: event.calendar?.allowsContentModifications ?? false, isRecurring: event.hasRecurrenceRules,
                           showsAsFree: Self.showsAsFree(event.availability),
                           seriesID: event.hasRecurrenceRules ? "ek-series-" + SHA256Digest.hex(identifier).prefix(32) : nil)
    }

    /// nil when the calendar does not record availability (then the title and calendar decide).
    private static func showsAsFree(_ availability: EKEventAvailability) -> Bool? {
        switch availability {
        case .free: true
        case .busy, .unavailable, .tentative: false
        case .notSupported: nil
        @unknown default: nil
        }
    }

    private func occurrence(_ ref: (identifier: String, occurrence: Date)) -> EKEvent? {
        guard let first = store.event(withIdentifier: ref.identifier) else { return nil }
        if !first.hasRecurrenceRules { return first }
        let window = store.predicateForEvents(withStart: ref.occurrence.addingTimeInterval(-86_400),
                                              end: ref.occurrence.addingTimeInterval(2 * 86_400), calendars: [first.calendar])
        return store.events(matching: window).first {
            ($0.eventIdentifier ?? $0.calendarItemIdentifier) == ref.identifier && ($0.occurrenceDate ?? $0.startDate) == ref.occurrence
        }
    }

    nonisolated private static func hex(_ color: CGColor?) -> String? {
        guard let color, let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = color.converted(to: srgb, intent: .defaultIntent, options: nil),
              let c = converted.components, c.count >= 3 else { return nil }
        let value = { (x: CGFloat) in Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", value(c[0]), value(c[1]), value(c[2]))
    }
}

// MARK: Apple Reminders (read only)

extension EventKitCalendarProvider {
    public var remindersAccess: CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    public func requestRemindersAccess() async -> CalendarAccess {
        do {
            _ = try await store.requestFullAccessToReminders()
        } catch {
            return remindersAccess
        }
        return remindersAccess
    }

    public func openReminders(dueFrom start: Date?, to end: Date) async -> [AppleReminder] {
        guard remindersAccess.canRead else { return [] }
        return await Self.fetchOpenReminders(dueFrom: start, to: end)
    }

    /// Runs off the main actor with its own store: EventKit calls back on its own queue, and
    /// the values are copied out there.
    nonisolated private static func fetchOpenReminders(dueFrom start: Date?, to end: Date) async -> [AppleReminder] {
        let store = EKEventStore()
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: start, ending: end, calendars: nil)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let calendar = Calendar.current
                let result = (reminders ?? []).map { reminder -> AppleReminder in
                    let components = reminder.dueDateComponents
                    return AppleReminder(id: reminder.calendarItemIdentifier, title: reminder.title ?? "Reminder",
                                         due: components.flatMap { calendar.date(from: $0) },
                                         dueHasTime: components?.hour != nil, listTitle: reminder.calendar?.title ?? "",
                                         listColorHex: reminder.calendar.flatMap { hex($0.cgColor) }, priority: reminder.priority)
                }
                continuation.resume(returning: result.sorted { ($0.due ?? .distantFuture, $0.title) < ($1.due ?? .distantFuture, $1.title) })
            }
        }
    }
}
