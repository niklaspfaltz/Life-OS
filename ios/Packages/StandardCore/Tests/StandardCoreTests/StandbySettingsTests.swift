import Foundation
import Testing
@testable import StandardCore

@Suite struct StandbySettingsTests {
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return c
    }

    func date(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: hour, minute: minute))!
    }

    @Test func nightWindowCrossesMidnight() {
        let settings = StandbySettings(nightStartHour: 22, nightEndHour: 7)
        #expect(settings.isNight(date(23), calendar: calendar))
        #expect(settings.isNight(date(3), calendar: calendar))
        #expect(!settings.isNight(date(7), calendar: calendar))
        #expect(!settings.isNight(date(12), calendar: calendar))
        var off = settings
        off.nightDim = false
        #expect(!off.isNight(date(23), calendar: calendar))
    }

    @Test func togglingKeepsCanonicalOrderAndOnePage() {
        var settings = StandbySettings(pages: [.flipClock, .today])
        settings.setEnabled(.weather, true)
        #expect(settings.pages == [.flipClock, .weather, .today])
        settings.setEnabled(.flipClock, false)
        settings.setEnabled(.weather, false)
        settings.setEnabled(.today, false)
        #expect(settings.pages == [.today])
    }

    @Test func decodingIsTolerant() throws {
        let json = #"{"pages":["today","hologram","flipClock"],"worldClockZones":["Asia/Tokyo","Mars/Base"]}"#
        let settings = try JSONDecoder().decode(StandbySettings.self, from: Data(json.utf8))
        #expect(settings.pages == [.today, .flipClock])
        #expect(settings.worldClockZones == ["Asia/Tokyo"])
        #expect(settings.nightDim)
        let empty = try JSONDecoder().decode(StandbySettings.self, from: Data("{}".utf8))
        #expect(empty == StandbySettings())
    }

    @Test func dayProgress() {
        #expect(StandbySettings.dayProgress(date(12), calendar: calendar) == 0.5)
        #expect(StandbySettings.dayProgress(date(6), startHour: 7, endHour: 23, calendar: calendar) == 0)
        #expect(StandbySettings.dayProgress(date(15), startHour: 7, endHour: 23, calendar: calendar) == 0.5)
    }
}
