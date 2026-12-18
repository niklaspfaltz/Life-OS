import Foundation
import Testing
@testable import StandardCore

@Suite struct ICalendarTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func feed(_ events: String, name: String = "Team") -> String {
        "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nX-WR-CALNAME:\(name)\r\n" + events + "END:VCALENDAR\r\n"
    }

    @Test func parsesEventsTimesAndText() throws {
        let text = feed("""
        BEGIN:VEVENT\r
        UID:a@x\r
        SUMMARY:Planning\\, Q3\r
        DESCRIPTION:Line one\\nline two that is folded\r
          over two lines\r
        LOCATION:Room 4\r
        DTSTART;TZID=W. Europe Standard Time:20260610T090000\r
        DTEND;TZID=W. Europe Standard Time:20260610T103000\r
        BEGIN:VALARM\r
        TRIGGER:-PT15M\r
        DESCRIPTION:Alarm text that must not leak\r
        END:VALARM\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:b@x\r
        SUMMARY:Call\r
        DTSTART:20260610T150000Z\r
        DURATION:PT45M\r
        TRANSP:TRANSPARENT\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:c@x\r
        SUMMARY:Holiday\r
        DTSTART;VALUE=DATE:20260611\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        SUMMARY:No start, skipped\r
        END:VEVENT\r

        """)
        let parsed = try ICalendar.parse(text, calendar: calendar)
        #expect(parsed.name == "Team")
        #expect(parsed.events.count == 3)
        let planning = try #require(parsed.events.first { $0.uid == "a@x" })
        #expect(planning.summary == "Planning, Q3")
        #expect(planning.notes == "Line one\nline two that is folded over two lines")
        #expect(planning.location == "Room 4")
        #expect(planning.start == date(2026, 6, 10, 9), "Windows zone names map to IANA zones")
        #expect(planning.duration == 90 * 60)
        let call = try #require(parsed.events.first { $0.uid == "b@x" })
        #expect(call.start == date(2026, 6, 10, 17), "UTC 15:00 is 17:00 in Berlin in summer")
        #expect(call.duration == 45 * 60 && call.isTransparent)
        let holiday = try #require(parsed.events.first { $0.uid == "c@x" })
        #expect(holiday.isAllDay && holiday.start == date(2026, 6, 11) && holiday.duration == 86_400)
    }

    @Test func rejectsWhatIsNotACalendar() {
        #expect(throws: ICalendar.ParseError.self) { try ICalendar.parse("<html>Sign in</html>", calendar: calendar) }
    }

    @Test func weeklySeriesWithExceptionsAndAMovedInstance() throws {
        let text = feed("""
        BEGIN:VEVENT\r
        UID:standup\r
        SUMMARY:Standup\r
        DTSTART;TZID=Europe/Berlin:20260302T091500\r
        DTEND;TZID=Europe/Berlin:20260302T093000\r
        RRULE:FREQ=WEEKLY;BYDAY=MO,WE\r
        EXDATE;TZID=Europe/Berlin:20260325T091500\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:standup\r
        RECURRENCE-ID;TZID=Europe/Berlin:20260330T091500\r
        SUMMARY:Standup (moved)\r
        DTSTART;TZID=Europe/Berlin:20260330T140000\r
        DTEND;TZID=Europe/Berlin:20260330T141500\r
        END:VEVENT\r

        """)
        let parsed = try ICalendar.parse(text, calendar: calendar)
        let window = DateInterval(start: date(2026, 3, 23), end: date(2026, 4, 2))
        let occurrences = parsed.occurrences(in: window, calendar: calendar)
        #expect(occurrences.map(\.start) == [date(2026, 3, 23, 9, 15), date(2026, 3, 30, 14), date(2026, 4, 1, 9, 15)],
                "25 March excluded; 30 March moved; 9:15 kept across the DST change on 29 March")
        #expect(occurrences[1].event.summary == "Standup (moved)")
    }

    @Test func oldSeriesStillReachToday() throws {
        let text = feed("""
        BEGIN:VEVENT\r
        UID:daily\r
        SUMMARY:Walk the dog\r
        DTSTART;TZID=Europe/Berlin:20100104T070000\r
        DTEND;TZID=Europe/Berlin:20100104T073000\r
        RRULE:FREQ=DAILY\r
        END:VEVENT\r

        """)
        let parsed = try ICalendar.parse(text, calendar: calendar)
        let window = DateInterval(start: date(2026, 6, 10), end: date(2026, 6, 12))
        #expect(parsed.occurrences(in: window, calendar: calendar).map(\.start) == [date(2026, 6, 10, 7), date(2026, 6, 11, 7)])
    }

    @Test func monthlyYearlyCountAndUntil() throws {
        let text = feed("""
        BEGIN:VEVENT\r
        UID:m\r
        SUMMARY:Book club\r
        DTSTART;TZID=Europe/Berlin:20260113T190000\r
        DTEND;TZID=Europe/Berlin:20260113T210000\r
        RRULE:FREQ=MONTHLY;BYDAY=2TU;COUNT=4\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:last\r
        SUMMARY:Payday\r
        DTSTART;VALUE=DATE:20260130\r
        RRULE:FREQ=MONTHLY;BYMONTHDAY=-1;UNTIL=20260430\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:y\r
        SUMMARY:Birthday\r
        DTSTART;VALUE=DATE:20200229\r
        RRULE:FREQ=YEARLY\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:x\r
        SUMMARY:Cancelled\r
        STATUS:CANCELLED\r
        DTSTART:20260210T100000Z\r
        END:VEVENT\r

        """)
        let parsed = try ICalendar.parse(text, calendar: calendar)
        let year = DateInterval(start: date(2026, 1, 1), end: date(2029, 1, 1))
        let all = parsed.occurrences(in: year, calendar: calendar)
        #expect(all.filter { $0.event.uid == "m" }.map(\.start)
                == [date(2026, 1, 13, 19), date(2026, 2, 10, 19), date(2026, 3, 10, 19), date(2026, 4, 14, 19)])
        #expect(all.filter { $0.event.uid == "last" }.map(\.start)
                == [date(2026, 1, 31), date(2026, 2, 28), date(2026, 3, 31), date(2026, 4, 30)])
        #expect(all.filter { $0.event.uid == "y" }.map(\.start) == [date(2028, 2, 29)], "29 February only in leap years")
        #expect(!all.contains { $0.event.uid == "x" })
    }

    @Test func subscriptionEntriesAreReadOnlyAndCanBeInformational() throws {
        let text = feed("""
        BEGIN:VEVENT\r
        UID:h\r
        SUMMARY:Pfingstmontag\r
        DTSTART;VALUE=DATE:20260525\r
        END:VEVENT\r

        """)
        let parsed = try ICalendar.parse(text, calendar: calendar)
        var subscription = CalendarSubscription(name: "Feiertage", colorHex: "#4A6382", host: "example.org")
        let window = DateInterval(start: date(2026, 5, 25), end: date(2026, 5, 26))
        let event = try #require(subscription.agendaEvents(from: parsed, in: window, calendar: calendar).first)
        #expect(!event.isEditable && event.isAllDay && event.calendarName == "Feiertage")
        #expect(CalendarSubscription.isSubscriptionEventID(event.id) && !event.id.hasPrefix("ek-"))
        #expect(event.showsAsFree == false)
        subscription.blocksTime = false
        #expect(subscription.agendaEvents(from: parsed, in: window, calendar: calendar).first?.showsAsFree == true)
        #expect(event.id == subscription.agendaEvents(from: parsed, in: window, calendar: calendar).first?.id, "Stable ids")

        #expect(subscription.needsRefresh(now: Date()))
        subscription.lastRefresh = Date()
        #expect(!subscription.needsRefresh(now: Date().addingTimeInterval(600)))
        #expect(subscription.needsRefresh(now: Date().addingTimeInterval(3_700)))
    }

    @Test func linksAreNormalizedAndUnsafeOnesRefused() throws {
        #expect(try CalendarSubscriptionLink.normalize(" webcal://p01-calendars.icloud.com/published/2/abc ").absoluteString
                == "https://p01-calendars.icloud.com/published/2/abc")
        #expect(try CalendarSubscriptionLink.normalize("https://calendar.google.com/calendar/ical/x/private-y/basic.ics").scheme == "https")
        #expect(throws: CalendarSubscriptionLink.Problem.notSecure) { try CalendarSubscriptionLink.normalize("http://example.org/a.ics") }
        #expect(throws: CalendarSubscriptionLink.Problem.hasPassword) { try CalendarSubscriptionLink.normalize("https://me:pw@example.org/a.ics") }
        #expect(throws: CalendarSubscriptionLink.Problem.empty) { try CalendarSubscriptionLink.normalize("  ") }
        #expect(throws: CalendarSubscriptionLink.Problem.notALink) { try CalendarSubscriptionLink.normalize("my calendar") }
    }

    @Test func everyProviderHasSteps() {
        #expect(Set(CalendarProviderGuide.all.map(\.id)).count == CalendarProviderGuide.all.count)
        for provider in CalendarProviderGuide.all {
            #expect(!provider.steps.isEmpty && !provider.methods.isEmpty, "\(provider.name)")
        }
        let names = CalendarProviderGuide.all.map(\.name).joined(separator: " ")
        for expected in ["Google", "Outlook", "Exchange", "Yahoo", "GMX", "iCloud", "Proton"] {
            #expect(names.contains(expected))
        }
    }
}
