import Foundation
import Testing
@testable import StandardCore

@Suite struct ScreenTimeTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return c
    }()

    func date(_ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: h, minute: min))!
    }

    @Test func averagesTrendAndStreak() {
        var s = ScreenTimeSettings(dailyGoalMinutes: 120)
        for day in 1...7 { s.log(200, on: date(12, day), calendar: calendar) }        // week before
        for day in 8...11 { s.log(100, on: date(12, day), calendar: calendar) }
        s.log(150, on: date(12, 7), calendar: calendar)
        let today = date(12, 11)
        #expect(s.average(weekEndingOn: today, calendar: calendar) == 136)    // Dec 5–11: 200, 200, 150, 4 × 100
        #expect(s.streakWithinGoal(today: today, calendar: calendar) == 4)
        #expect(s.trend(weekEndingOn: today, calendar: calendar)! < 0)
        s.log(nil, on: today, calendar: calendar)
        #expect(s.streakWithinGoal(today: today, calendar: calendar) == 3)
    }

    @Test func pauseGraceAfterContinue() {
        var s = ScreenTimeSettings(methods: [.mindfulPause], graceMinutes: 10)
        let now = date(12, 11, 15)
        #expect(s.shouldPause("Instagram", now: now))
        s.recordPause("Instagram", continued: true, at: now, calendar: calendar)
        #expect(!s.shouldPause("instagram ", now: now.addingTimeInterval(300)))
        #expect(s.shouldPause("TikTok", now: now.addingTimeInterval(300)))
        #expect(s.shouldPause("Instagram", now: now.addingTimeInterval(700)))
        s.recordPause("TikTok", continued: false, at: now, calendar: calendar)
        #expect(s.pauseTally(on: now, calendar: calendar) == PauseTally(continued: 1, stopped: 1))
        s.methods = []
        #expect(!s.shouldPause("TikTok", now: now))
    }

    @Test func phoneFreeWindowsAcrossMidnight() {
        let night = PhoneFreeWindow(name: "Night", startMinutes: 22 * 60, endMinutes: 7 * 60, weekdays: [6])   // Friday night
        #expect(night.contains(date(12, 11, 23), calendar: calendar))       // Fri 23:00
        #expect(night.contains(date(12, 12, 6), calendar: calendar))        // Sat 06:00, started Friday
        #expect(!night.contains(date(12, 12, 23), calendar: calendar))      // Sat 23:00
        #expect(!night.contains(date(12, 11, 12), calendar: calendar))
    }

    @Test func remindersFollowMethods() {
        var s = ScreenTimeSettings(methods: [.dailyLimit, .bedtime, .phoneFree, .weeklyCheckIn], checkInWeekday: 1)
        let now = date(12, 11, 20)    // Friday 20:00
        let reminders = s.reminders(from: now, days: 3, calendar: calendar)
        #expect(Set(reminders.map(\.id)).count == reminders.count)
        #expect(reminders.first?.title == "Screen time today")
        #expect(reminders.filter { $0.title == "Screen time check-in" }.count == 1)   // Sunday
        #expect(reminders.filter { $0.title.hasPrefix("Phone-free") }.count == 2)    // dinner today has passed
        s.log(90, on: now, calendar: calendar)
        #expect(!s.reminders(from: now, days: 1, calendar: calendar).contains { $0.title == "Screen time today" })
        #expect(ScreenTimeSettings().reminders(from: now, calendar: calendar).isEmpty)
    }

    @Test func tolerantDecoding() throws {
        let s = try JSONDecoder().decode(ScreenTimeSettings.self, from: Data(#"{"methods":["dailyLimit","futureThing"],"dailyGoalMinutes":90}"#.utf8))
        #expect(s.methods == [.dailyLimit])
        #expect(s.dailyGoalMinutes == 90)
        #expect(s.pauseSeconds == 10)
    }
}
