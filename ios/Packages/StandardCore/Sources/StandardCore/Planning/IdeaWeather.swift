import Foundation

/// What the forecast means for ideas: when rain or snow is likely and how warm each day gets.
/// Made on the device from the weather report; outdoor ideas are not suggested into the rain.
public struct IdeaWeather: Hashable, Sendable {
    /// Hours with rain or snow likely (a wet condition and a chance of 50 % or more).
    public var wetHours: [DateInterval]
    /// Each forecast day's high in °C, by day key.
    public var highs: [String: Double]

    /// Days this warm (°C) are good for being outside.
    public static let mild: ClosedRange<Double> = 12...28

    public init(wetHours: [DateInterval] = [], highs: [String: Double] = [:]) {
        self.wetHours = wetHours
        self.highs = highs
    }

    public init(report: WeatherReport, calendar: Calendar) {
        wetHours = report.hours
            .filter { WeatherCondition(code: $0.code).isWet && ($0.precipitationChance ?? 100) >= 50 }
            .map { DateInterval(start: $0.time, duration: 3600) }
        var highs: [String: Double] = [:]
        for day in report.days {
            let high = report.unit == .fahrenheit ? (day.high - 32) * 5 / 9 : day.high
            highs[DayMath.dayKey(day.date, calendar: calendar)] = highs[DayMath.dayKey(day.date, calendar: calendar)] ?? high
        }
        self.highs = highs
    }

    /// Whether rain or snow is likely at some point in `interval`. Hours the forecast does not
    /// cover count as dry.
    public func isWet(_ interval: DateInterval) -> Bool {
        wetHours.contains { $0.start < interval.end && $0.end > interval.start }
    }

    /// Whether the day is warm enough, and not too hot, to be outside.
    public func isMild(dayKey: String) -> Bool {
        highs[dayKey].map { Self.mild.contains($0) } ?? false
    }
}
