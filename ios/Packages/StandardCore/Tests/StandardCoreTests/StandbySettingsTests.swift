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
        #expect(!empty.openWhenCharging)
        #expect(empty.closeWhenUnplugged)
        #expect(empty.alwaysLandscape, "Settings saved before the option existed show standby sideways")
        let upright = try JSONDecoder().decode(StandbySettings.self, from: Data(#"{"alwaysLandscape":false}"#.utf8))
        #expect(!upright.alwaysLandscape)
        #expect(try JSONDecoder().decode(StandbySettings.self, from: JSONEncoder().encode(upright)) == upright)
        let charging = try JSONDecoder().decode(StandbySettings.self, from: Data(#"{"openWhenCharging":true,"closeWhenUnplugged":"no"}"#.utf8))
        #expect(charging.openWhenCharging)
        #expect(charging.closeWhenUnplugged)
        let roundTrip = try JSONDecoder().decode(StandbySettings.self, from: JSONEncoder().encode(charging))
        #expect(roundTrip == charging)
    }

    @Test func requestedPageIsShownEvenWhenSwitchedOff() {
        let settings = StandbySettings(pages: [.flipClock, .weather])
        #expect(settings.shownPages(requested: nil) == [.flipClock, .weather])
        #expect(settings.shownPages(requested: .weather) == [.flipClock, .weather])
        #expect(settings.shownPages(requested: .prayer) == [.flipClock, .weather, .prayer])
        #expect(StandbySettings(pages: []).shownPages(requested: nil) == [.flipClock])
    }

    @Test func chargingOpensAndUnpluggingCloses() {
        let settings = StandbySettings(openWhenCharging: true)
        #expect(settings.powerAction(from: .unplugged, to: .charging, isShowing: false) == .open)
        #expect(settings.powerAction(from: .unplugged, to: .full, isShowing: false) == .open)
        // Already open, a first reading, or still on the charger: nothing happens.
        #expect(settings.powerAction(from: .unplugged, to: .charging, isShowing: true) == nil)
        #expect(settings.powerAction(from: .unknown, to: .charging, isShowing: false) == nil)
        #expect(settings.powerAction(from: .charging, to: .full, isShowing: false) == nil)
        #expect(settings.powerAction(from: .charging, to: .unplugged, isShowing: true) == .close)
        #expect(settings.powerAction(from: .full, to: .unplugged, isShowing: true) == .close)
        #expect(settings.powerAction(from: .charging, to: .unplugged, isShowing: false) == nil)
        #expect(settings.powerAction(from: .unknown, to: .unplugged, isShowing: true) == nil)

        let manual = StandbySettings(openWhenCharging: false, closeWhenUnplugged: false)
        #expect(manual.powerAction(from: .unplugged, to: .charging, isShowing: false) == nil)
        #expect(manual.powerAction(from: .charging, to: .unplugged, isShowing: true) == nil)
    }

    @Test func dayProgress() {
        #expect(StandbySettings.dayProgress(date(12), calendar: calendar) == 0.5)
        #expect(StandbySettings.dayProgress(date(6), startHour: 7, endHour: 23, calendar: calendar) == 0)
        #expect(StandbySettings.dayProgress(date(15), startHour: 7, endHour: 23, calendar: calendar) == 0.5)
    }
}
