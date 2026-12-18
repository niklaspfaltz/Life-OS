import Foundation

/// Sun-based times for prayer schedules: dawn, sunrise, noon, afternoon, sunset, nightfall.
/// The standard astronomical method used by most prayer-time tools (accurate to a minute
/// or two; local customs and mosque timetables may differ slightly).
public enum SolarEvent: String, Codable, CaseIterable, Sendable {
    case dawn, sunrise, noon, afternoon, sunset, nightfall

    public var title: String {
        switch self {
        case .dawn: "Dawn"
        case .sunrise: "Sunrise"
        case .noon: "Midday"
        case .afternoon: "Afternoon"
        case .sunset: "Sunset"
        case .nightfall: "Nightfall"
        }
    }
}

/// How dawn and nightfall are defined (sun angles below the horizon).
public enum PrayerCalculationMethod: String, Codable, CaseIterable, Sendable {
    case muslimWorldLeague, northAmerica, egypt, ummAlQura, karachi

    public var title: String {
        switch self {
        case .muslimWorldLeague: "Muslim World League"
        case .northAmerica: "ISNA (North America)"
        case .egypt: "Egyptian General Authority"
        case .ummAlQura: "Umm al-Qura (Makkah)"
        case .karachi: "University of Karachi"
        }
    }

    var dawnAngle: Double {
        switch self {
        case .muslimWorldLeague, .karachi: 18
        case .northAmerica: 15
        case .egypt: 19.5
        case .ummAlQura: 18.5
        }
    }

    /// Angle for nightfall, or nil when it is a fixed time after sunset.
    var nightfallAngle: Double? {
        switch self {
        case .muslimWorldLeague: 17
        case .northAmerica: 15
        case .egypt: 17.5
        case .karachi: 18
        case .ummAlQura: nil
        }
    }
}

public struct SolarTimes: Equatable, Sendable {
    public var dawn: Date?
    public var sunrise: Date?
    public var noon: Date
    public var afternoon: Date?
    public var sunset: Date?
    public var nightfall: Date?

    public func time(of event: SolarEvent) -> Date? {
        switch event {
        case .dawn: dawn
        case .sunrise: sunrise
        case .noon: noon
        case .afternoon: afternoon
        case .sunset: sunset
        case .nightfall: nightfall
        }
    }

    /// Times for the calendar day `day` (in `calendar`'s time zone) at a place.
    /// `hanafiAfternoon` uses shadow length 2 instead of 1 for the afternoon time.
    public static func compute(day: Date, latitude: Double, longitude: Double, method: PrayerCalculationMethod = .muslimWorldLeague,
                               hanafiAfternoon: Bool = false, calendar: Calendar = .current) -> SolarTimes {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        let year = parts.year ?? 2000, month = parts.month ?? 1, dayOfMonth = parts.day ?? 1
        let jd = julianDate(year: year, month: month, day: dayOfMonth) - longitude / (15 * 24)

        func sun(_ fraction: Double) -> (declination: Double, equation: Double) {
            let d = jd + fraction - 2_451_545.0
            let g = fixAngle(357.529 + 0.985_600_28 * d)
            let q = fixAngle(280.459 + 0.985_647_36 * d)
            let l = fixAngle(q + 1.915 * sin(g.radians) + 0.020 * sin((2 * g).radians))
            let e = 23.439 - 0.000_000_36 * d
            let ra = fixHour(atan2(cos(e.radians) * sin(l.radians), cos(l.radians)).degrees / 15)
            return (asin(sin(e.radians) * sin(l.radians)).degrees, q / 15 - ra)
        }
        func midDay(_ fraction: Double) -> Double { fixHour(12 - sun(fraction).equation) }
        func angleTime(_ angle: Double, _ fraction: Double, before: Bool) -> Double? {
            let decl = sun(fraction).declination
            let cosT = (-sin(angle.radians) - sin(decl.radians) * sin(latitude.radians)) / (cos(decl.radians) * cos(latitude.radians))
            guard (-1...1).contains(cosT) else { return nil }
            let t = acos(cosT).degrees / 15
            return midDay(fraction) + (before ? -t : t)
        }
        func afternoonTime(_ factor: Double, _ fraction: Double) -> Double? {
            let decl = sun(fraction).declination
            let angle = -atan(1 / (factor + tan(abs(latitude - decl).radians))).degrees
            return angleTime(angle, fraction, before: false)
        }

        let riseSet = 0.833
        let noonHours = midDay(12 / 24)
        let sunriseHours = angleTime(riseSet, 6 / 24, before: true)
        let sunsetHours = angleTime(riseSet, 18 / 24, before: false)
        var dawnHours = angleTime(method.dawnAngle, 5 / 24, before: true)
        var nightHours: Double?
        if let angle = method.nightfallAngle {
            nightHours = angleTime(angle, 18 / 24, before: false)
        } else if let sunsetHours {
            nightHours = sunsetHours + 1.5
        }
        // Far north in summer the sun never gets deep enough: use a part of the night
        // proportional to the angle (the "angle-based" rule).
        if let rise = sunriseHours, let set = sunsetHours {
            let night = 24 - (set - rise)
            if dawnHours == nil { dawnHours = rise - night * method.dawnAngle / 60 }
            if nightHours == nil, let angle = method.nightfallAngle { nightHours = set + night * angle / 60 }
        }
        let afternoonHours = afternoonTime(hanafiAfternoon ? 2 : 1, 13 / 24)

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let base = utc.date(from: DateComponents(year: year, month: month, day: dayOfMonth)) ?? day
        func date(_ hours: Double?) -> Date? {
            guard let hours, hours.isFinite else { return nil }
            let seconds = ((hours - longitude / 15) * 3600).rounded()
            return base.addingTimeInterval(seconds)
        }
        return SolarTimes(dawn: date(dawnHours), sunrise: date(sunriseHours), noon: date(noonHours) ?? base,
                          afternoon: date(afternoonHours), sunset: date(sunsetHours), nightfall: date(nightHours))
    }

    static func julianDate(year: Int, month: Int, day: Int) -> Double {
        var y = year, m = month
        if m <= 2 { y -= 1; m += 12 }
        let a = (Double(y) / 100).rounded(.down)
        let b = 2 - a + (a / 4).rounded(.down)
        return (365.25 * Double(y + 4716)).rounded(.down) + (30.6001 * Double(m + 1)).rounded(.down) + Double(day) + b - 1524.5
    }

    static func fixAngle(_ a: Double) -> Double { let r = a.truncatingRemainder(dividingBy: 360); return r < 0 ? r + 360 : r }
    static func fixHour(_ h: Double) -> Double { let r = h.truncatingRemainder(dividingBy: 24); return r < 0 ? r + 24 : r }
}

private extension Double {
    var radians: Double { self * .pi / 180 }
    var degrees: Double { self * 180 / .pi }
}
