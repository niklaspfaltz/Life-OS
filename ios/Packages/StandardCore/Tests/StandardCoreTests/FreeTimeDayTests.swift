import Foundation
import Testing
@testable import StandardCore

@Suite struct FreeTimeDayTests {
    /// Wednesday, 9 December 2026; active hours 07:00–22:00 (900 minutes).
    let day = date(2026, 12, 9)

    func event(_ title: String, _ start: Date, _ end: Date, calendar: String? = nil) -> AgendaEvent {
        AgendaEvent(id: title, title: title, start: start, end: end, calendarName: calendar, source: .apple)
    }

    func session(_ start: Date, _ end: Date, focused minutes: Int, label: String? = nil, category: String? = nil) -> FocusSessionSnapshot {
        FocusSessionSnapshot(startedAt: start, endedAt: end, focusedSeconds: TimeInterval(minutes * 60), category: category, label: label)
    }

    func entry(_ day: Date, _ activity: String, _ minutes: Int) -> FreeTimeEntrySnapshot {
        FreeTimeEntrySnapshot(day: day, activity: activity, minutes: minutes, createdAt: day.addingTimeInterval(20 * 3600))
    }

    @Test func calendarAndFocusComeFromTheAppAndTheRestIsFree() {
        let overview = FreeTimeDayOverview.build(
            day: date(2026, 12, 9, 21),
            events: [event("Schule", date(2026, 12, 9, 8), date(2026, 12, 9, 15), calendar: "Schule"),
                     event("Football", date(2026, 12, 9, 18), date(2026, 12, 9, 19, 30)),
                     event("Late show", date(2026, 12, 9, 22, 30), date(2026, 12, 9, 23, 30))],
            rules: [], activeHours: .standard,
            focusSessions: [session(date(2026, 12, 9, 15, 30), date(2026, 12, 9, 17), focused: 90, label: "Homework"),
                            session(date(2026, 12, 9, 20), date(2026, 12, 9, 20, 30), focused: 30, label: " homework "),
                            session(date(2026, 12, 9, 10), date(2026, 12, 9, 10, 30), focused: 30, label: "During school"),
                            session(date(2026, 12, 8, 16), date(2026, 12, 8, 17), focused: 60, label: "Yesterday")],
            logged: [entry(day, "Gaming", 60), entry(day, "Walk", 30), entry(date(2026, 12, 8), "Reading", 45)],
            screenTimeMinutes: 135, calendar: testCalendar)

        #expect(overview.day == day)
        #expect(overview.activeMinutes == 900)
        #expect(overview.calendarMinutes == 420 + 90)
        #expect(overview.focus == [FreeTimeDayOverview.Focus(label: "Homework", minutes: 120)])
        #expect(overview.focusMinutes == 120)
        #expect(overview.freeMinutes == 900 - 510 - 120)
        #expect(overview.loggedMinutes == 90)
        #expect(overview.unloggedMinutes == 270 - 90)
        #expect(overview.screenTimeMinutes == 135)
        #expect(overview.calendarMinutes + overview.focusMinutes + overview.freeMinutes == overview.activeMinutes)
    }

    @Test func claudeSeesTheSplitWithoutScreenTimeAndLabelsOnlyWithFocus() {
        let overview = FreeTimeDayOverview.build(
            day: day, events: [event("Schule", date(2026, 12, 9, 8), date(2026, 12, 9, 15))], rules: [], activeHours: .standard,
            focusSessions: [session(date(2026, 12, 9, 16), date(2026, 12, 9, 17), focused: 60, label: "Homework")],
            logged: [entry(day, "Gaming", 60)], screenTimeMinutes: 200, calendar: testCalendar)
        let builder = BridgePayloadBuilder(calendar: testCalendar)
        let shared = builder.freeTimeDay(overview, includeFocusLabels: true, updatedAt: day)
        #expect(shared.kind == .freeTimeDay)
        #expect(shared.module == .freeTime)
        #expect(shared.id == "2026-12-09")
        #expect(shared.payload["date"] == "2026-12-09")
        #expect(shared.payload["activeMinutes"] == 900)
        #expect(shared.payload["calendarMinutes"] == 420)
        #expect(shared.payload["focusMinutes"] == 60)
        #expect(shared.payload["focus"] == [["label": "Homework", "minutes": 60]])
        #expect(shared.payload["freeMinutes"] == 420)
        // What is logged comes from the entries; screen time stays on the device.
        #expect(shared.payload["loggedMinutes"] == nil)
        #expect(!shared.payload.jsonString().contains("200"))

        let withoutFocus = builder.freeTimeDay(overview, includeFocusLabels: false, updatedAt: day)
        #expect(withoutFocus.payload["focus"] == nil)
        #expect(withoutFocus.payload["focusMinutes"] == 60)
        #expect(!withoutFocus.payload.jsonString().contains("Homework"))

        // get_free_time joins the split with what is logged that day.
        let profile = builder.freeTimeProfile(FreeTimeProfile(), updatedAt: day)
        let reader = BridgeReader(calendar: testCalendar, now: date(2026, 12, 9, 21), records: [
            profile, shared, builder.freeTimeEntry(entry(day, "Gaming", 60)),
        ])
        let week = try? reader.run("get_free_time", arguments: [:])
        #expect(week?["daySplits"] == [[
            "date": "2026-12-09", "activeMinutes": 900, "calendarMinutes": 420, "focusMinutes": 60,
            "focus": [["label": "Homework", "minutes": 60]], "freeMinutes": 420, "loggedMinutes": 60, "unloggedMinutes": 360,
        ]])
    }

    @Test func entriesThatDoNotBlockTimeStayFreeTime() {
        let rule = AvailabilityRule(match: .title, value: "Hockey", category: .flexible, origin: .user, createdAt: day)
        let events = [event("Weihnachtsessen Hockey", date(2026, 12, 9, 18), date(2026, 12, 9, 21))]
        let blocked = FreeTimeDayOverview.build(day: day, events: events, rules: [], activeHours: .standard, focusSessions: [],
                                                logged: [], screenTimeMinutes: nil, calendar: testCalendar)
        let free = FreeTimeDayOverview.build(day: day, events: events, rules: [rule], activeHours: .standard, focusSessions: [],
                                             logged: [], screenTimeMinutes: nil, calendar: testCalendar)
        #expect(blocked.calendarMinutes == 180)
        #expect(free.calendarMinutes == 0)
        #expect(free.freeMinutes == 900)
        #expect(free.screenTimeMinutes == nil)
    }

    @Test func focusCountsOnceAndAtMostForTheTimeFocused() {
        let overview = FreeTimeDayOverview.build(
            day: day, events: [], rules: [], activeHours: .standard,
            focusSessions: [session(date(2026, 12, 9, 14), date(2026, 12, 9, 16), focused: 30, category: "Study"),
                            session(date(2026, 12, 9, 15), date(2026, 12, 9, 15, 45), focused: 45, label: "Overlap"),
                            session(date(2026, 12, 9, 9), date(2026, 12, 9, 9, 20), focused: 20),
                            session(date(2026, 12, 9, 6), date(2026, 12, 9, 7, 30), focused: 90, label: "Early"),
                            session(date(2026, 12, 9, 12), date(2026, 12, 9, 12), focused: 10, label: "Empty")],
            logged: [], screenTimeMinutes: nil, calendar: testCalendar)
        #expect(overview.focus == [FreeTimeDayOverview.Focus(label: "Early", minutes: 30),
                                   FreeTimeDayOverview.Focus(label: "Study", minutes: 30),
                                   FreeTimeDayOverview.Focus(label: FreeTimeDayOverview.unlabeledFocus, minutes: 20)])
        #expect(overview.freeMinutes == 900 - 80)
    }

    @Test func moreLoggedThanFreeLeavesNothingToLog() {
        let overview = FreeTimeDayOverview.build(
            day: day, events: [event("Work", date(2026, 12, 9, 7), date(2026, 12, 9, 21))], rules: [], activeHours: .standard,
            focusSessions: [], logged: [entry(day, "Gaming", 120)], screenTimeMinutes: nil, calendar: testCalendar)
        #expect(overview.freeMinutes == 60)
        #expect(overview.unloggedMinutes == 0)
    }

    @Test func subtractKeepsShortPieces() {
        let pieces = FreeTimeDayOverview.subtract([interval(date(2026, 12, 9, 10, 5), date(2026, 12, 9, 11))],
                                                  from: [interval(date(2026, 12, 9, 10), date(2026, 12, 9, 12))])
        #expect(pieces == [interval(date(2026, 12, 9, 10), date(2026, 12, 9, 10, 5)), interval(date(2026, 12, 9, 11), date(2026, 12, 9, 12))])
    }

    @Test func sleepAndLinkedTravelFillOnlyUnoccupiedMinutes() {
        let night = DateInterval(start: day, end: date(2026, 12, 9, 8))
        let journey = DateInterval(start: date(2026, 12, 9, 7, 50), end: date(2026, 12, 9, 8, 40))
        let overview = FreeTimeDayOverview.build(day: day,
            events: [event("Class", date(2026, 12, 9, 8, 30), date(2026, 12, 9, 9, 30))],
            rules: [], activeHours: .standard,
            focusSessions: [session(date(2026, 12, 9, 8), date(2026, 12, 9, 9), focused: 60)],
            logged: [], screenTimeMinutes: nil, calendar: testCalendar, sleep: [night, night], travel: [journey, journey])
        #expect(overview.recordedSleepMinutes == 480)
        #expect(overview.sleepMinutes == 60)
        #expect(overview.travelMinutes == 30)
        #expect(overview.focusMinutes == 0)
        #expect(overview.productiveMinutes == 150)
        #expect(overview.freeMinutes == 750)
    }
}
