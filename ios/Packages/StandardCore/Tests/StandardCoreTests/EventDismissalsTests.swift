import Foundation
import Testing
@testable import StandardCore

@Suite struct EventDismissalsTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func event(_ id: String, series: String? = nil, offset: TimeInterval = 0) -> AgendaEvent {
        AgendaEvent(id: id, title: "Hockey", start: start.addingTimeInterval(offset), end: start.addingTimeInterval(offset + 3_600),
                    source: .apple, isEditable: false, isRecurring: series != nil, seriesID: series)
    }

    @Test func oneOccurrenceLeavesTheRestOfTheSeries() {
        var dismissals = EventDismissals()
        let first = event("a", series: "s")
        let second = event("b", series: "s", offset: 7 * 86_400)
        dismissals.dismiss(first)
        #expect(dismissals.isDismissed(first))
        #expect(!dismissals.isDismissed(second))
        let split = dismissals.partition([first, second])
        #expect(split.kept.map(\.id) == ["b"])
        #expect(split.dismissed.map(\.id) == ["a"])
    }

    @Test func wholeSeriesAndRestore() {
        var dismissals = EventDismissals()
        let first = event("a", series: "s")
        let second = event("b", series: "s", offset: 7 * 86_400)
        dismissals.dismiss(first, wholeSeries: true)
        #expect(dismissals.isDismissed(second))
        #expect(dismissals.dismissesSeries(of: second))
        dismissals.restore(second)
        #expect(!dismissals.isDismissed(first))
        #expect(dismissals.isEmpty)
    }

    @Test func singleEntryIgnoresWholeSeriesFlag() {
        var dismissals = EventDismissals()
        let single = event("x")
        dismissals.dismiss(single, wholeSeries: true)
        #expect(dismissals.isDismissed(single))
        #expect(dismissals.series.isEmpty)
    }

    @Test func pruningForgetsPastOccurrencesOnly() {
        var dismissals = EventDismissals()
        dismissals.dismiss(event("old"))
        dismissals.dismiss(event("new", offset: 10 * 86_400))
        dismissals.dismiss(event("rep", series: "s"), wholeSeries: true)
        let pruned = dismissals.pruned(endedBefore: start.addingTimeInterval(5 * 86_400))
        #expect(pruned.occurrences.keys.sorted() == ["new"])
        #expect(pruned.series == ["s"])
    }

    @Test func decodesOlderOrPartialData() throws {
        let decoded = try JSONDecoder().decode(EventDismissals.self, from: Data("{}".utf8))
        #expect(decoded.isEmpty)
        let event = try JSONDecoder().decode(AgendaEvent.self, from: JSONEncoder().encode(event("e")))
        #expect(event.seriesID == nil)
    }
}
