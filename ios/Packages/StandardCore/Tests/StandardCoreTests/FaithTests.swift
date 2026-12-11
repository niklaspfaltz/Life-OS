import Foundation
import Testing
@testable import StandardCore

@Suite struct FaithTests {
    func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    func minutes(_ date: Date?, _ calendar: Calendar) -> Int {
        guard let date else { return -1 }
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    @Test func zurichInDecember() {
        let cal = calendar("Europe/Zurich")
        let day = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))!
        let t = SolarTimes.compute(day: day, latitude: 47.3769, longitude: 8.5417, calendar: cal)
        // Published: sunrise about 08:05, solar noon about 12:19, sunset about 16:33 (CET).
        #expect(abs(minutes(t.sunrise, cal) - (8 * 60 + 5)) <= 4)
        #expect(abs(minutes(t.noon, cal) - (12 * 60 + 19)) <= 3)
        #expect(abs(minutes(t.sunset, cal) - (16 * 60 + 33)) <= 4)
        let order = [t.dawn, t.sunrise, t.noon, t.afternoon, t.sunset, t.nightfall].compactMap { $0 }
        #expect(order.count == 6)
        #expect(order == order.sorted())
    }

    @Test func equatorAtEquinox() {
        let cal = calendar("UTC")
        let day = cal.date(from: DateComponents(year: 2026, month: 3, day: 20))!
        let t = SolarTimes.compute(day: day, latitude: 0, longitude: 0, calendar: cal)
        #expect(abs(minutes(t.noon, cal) - (12 * 60 + 7)) <= 3)
        #expect(abs(minutes(t.sunrise, cal) - (6 * 60 + 4)) <= 5)
        #expect(abs(minutes(t.sunset, cal) - (18 * 60 + 11)) <= 5)
        // Hanafi afternoon is later than the standard one.
        let hanafi = SolarTimes.compute(day: day, latitude: 0, longitude: 0, hanafiAfternoon: true, calendar: cal)
        #expect(hanafi.afternoon! > t.afternoon!)
        // Umm al-Qura: nightfall 90 minutes after sunset.
        let umm = SolarTimes.compute(day: day, latitude: 0, longitude: 0, method: .ummAlQura, calendar: cal)
        #expect(umm.nightfall!.timeIntervalSince(umm.sunset!) == 5400)
    }

    @Test func farNorthInSummerStillHasDawn() {
        let cal = calendar("Europe/Oslo")
        let day = cal.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 12))!
        let t = SolarTimes.compute(day: day, latitude: 59.91, longitude: 10.75, calendar: cal)
        #expect(t.dawn != nil)
        #expect(t.nightfall != nil)
        #expect(t.dawn! < t.sunrise!)
    }

    @Test func choosingFaithSetsPresetsAndPrivacyDefaults() {
        var settings = FaithSettings()
        #expect(!settings.isActive)
        settings.choose(.muslim)
        #expect(settings.isActive)
        #expect(settings.slots.filter(\.isOn).map(\.name) == ["Fajr", "Dhuhr", "Asr", "Maghrib", "Isha"])
        settings.remindersOn = true
        settings.choose(.nonReligious)
        #expect(!settings.isActive)
        #expect(!settings.remindersOn)
        #expect(settings.slots.isEmpty)
        #expect(Faith.allCases.filter(\.hasPractice).allSatisfy { !$0.presetSlots.isEmpty })
    }

    @Test func scheduleNeedsPlaceForSunTimes() {
        let cal = calendar("Europe/Zurich")
        var settings = FaithSettings()
        settings.choose(.jewish)
        // Friday 11 Dec 2026: Shabbat candles included.
        let friday = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 6))!
        #expect(settings.schedule(on: friday, place: nil, calendar: cal).isEmpty)
        #expect(settings.missingPlace(fallback: nil))
        let zurich = Place(name: "Zurich", latitude: 47.3769, longitude: 8.5417)
        let items = settings.schedule(on: friday, place: zurich, calendar: cal)
        #expect(items.map(\.slot.name) == ["Shacharit", "Mincha", "Shabbat candles", "Maariv"])
        let saturday = cal.date(byAdding: .day, value: 1, to: friday)!
        #expect(!settings.schedule(on: saturday, place: zurich, calendar: cal).contains { $0.slot.name == "Shabbat candles" })
    }

    @Test func remindersAndNext() {
        let cal = calendar("Europe/Zurich")
        var settings = FaithSettings()
        settings.choose(.christian)
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 8))!   // Friday
        #expect(settings.reminders(from: now, place: nil, calendar: cal).isEmpty)
        settings.remindersOn = true
        let reminders = settings.reminders(from: now, days: 3, place: nil, calendar: cal)
        // Fri: evening. Sat: morning, evening. Sun: morning, service, evening.
        #expect(reminders.count == 6)
        #expect(Set(reminders.map(\.id)).count == reminders.count)
        let next = settings.next(after: now, place: nil, calendar: cal)
        #expect(next?.slot.name == "Evening prayer")
    }

    @Test func streakCountsBackFromTodayOrYesterday() {
        let cal = calendar("Europe/Zurich")
        let today = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 9))!
        var settings = FaithSettings()
        settings.prayedDays = ["2026-12-10", "2026-12-09", "2026-12-07"]
        #expect(settings.streak(today: today, calendar: cal) == 2)
        settings.prayedDays.insert("2026-12-11")
        #expect(settings.streak(today: today, calendar: cal) == 3)
    }

    @Test func decodingIsTolerant() throws {
        let settings = try JSONDecoder().decode(FaithSettings.self, from: Data(#"{"faith":"hindu","method":"unknown"}"#.utf8))
        #expect(settings.faith == .hindu)
        #expect(settings.method == .muslimWorldLeague)
    }
}
