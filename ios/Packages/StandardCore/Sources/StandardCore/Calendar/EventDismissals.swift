import Foundation

/// Calendar entries the user said do not concern them ("Christmas dinner, hockey club"): they
/// stay in the calendar, but the planner, Home, widgets and Claude treat the time as free and
/// leave the entry out. One occurrence or a whole repeating series; both can be undone.
public struct EventDismissals: Codable, Hashable, Sendable {
    /// Occurrence id → the occurrence's end, so entries that are over can be forgotten.
    public var occurrences: [String: Date]
    /// `AgendaEvent.seriesID` values: every occurrence of the series.
    public var series: Set<String>

    public init(occurrences: [String: Date] = [:], series: Set<String> = []) {
        self.occurrences = occurrences
        self.series = series
    }

    private enum CodingKeys: String, CodingKey { case occurrences, series }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        occurrences = try c.decodeIfPresent([String: Date].self, forKey: .occurrences) ?? [:]
        series = try c.decodeIfPresent(Set<String>.self, forKey: .series) ?? []
    }

    public var isEmpty: Bool { occurrences.isEmpty && series.isEmpty }
    public var count: Int { occurrences.count + series.count }

    public func isDismissed(_ event: AgendaEvent) -> Bool {
        if occurrences[event.id] != nil { return true }
        if let id = event.seriesID, series.contains(id) { return true }
        return false
    }

    /// Whether the whole series of `event` is dismissed (not only this occurrence).
    public func dismissesSeries(of event: AgendaEvent) -> Bool {
        event.seriesID.map(series.contains) ?? false
    }

    /// - Parameter wholeSeries: every occurrence of a repeating entry; ignored for single entries.
    public mutating func dismiss(_ event: AgendaEvent, wholeSeries: Bool = false) {
        if wholeSeries, let id = event.seriesID {
            series.insert(id)
        } else {
            occurrences[event.id] = event.end
        }
    }

    /// Brings the entry back, together with its series if the series was dismissed.
    public mutating func restore(_ event: AgendaEvent) {
        occurrences[event.id] = nil
        if let id = event.seriesID { series.remove(id) }
    }

    /// Splits entries into the ones that count and the ones the user dismissed.
    public func partition(_ events: [AgendaEvent]) -> (kept: [AgendaEvent], dismissed: [AgendaEvent]) {
        var kept: [AgendaEvent] = []
        var dismissed: [AgendaEvent] = []
        for event in events {
            if isDismissed(event) { dismissed.append(event) } else { kept.append(event) }
        }
        return (kept, dismissed)
    }

    /// Forgets dismissed occurrences that ended before `date` (series are kept).
    public func pruned(endedBefore date: Date) -> EventDismissals {
        EventDismissals(occurrences: occurrences.filter { $0.value >= date }, series: series)
    }
}
