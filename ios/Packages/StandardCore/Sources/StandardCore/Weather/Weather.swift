import Foundation

public enum TemperatureUnit: String, Codable, CaseIterable, Sendable {
    case celsius, fahrenheit
    public var symbol: String { self == .celsius ? "°C" : "°F" }
}

/// A WMO weather code as Open-Meteo reports it, with an SF Symbol and a short description.
public struct WeatherCondition: Hashable, Sendable {
    public let code: Int

    public init(code: Int) { self.code = code }

    public var title: String {
        switch code {
        case 0: "Clear"
        case 1: "Mostly clear"
        case 2: "Partly cloudy"
        case 3: "Overcast"
        case 45, 48: "Fog"
        case 51, 53, 55: "Drizzle"
        case 56, 57: "Freezing drizzle"
        case 61: "Light rain"
        case 63: "Rain"
        case 65: "Heavy rain"
        case 66, 67: "Freezing rain"
        case 71: "Light snow"
        case 73: "Snow"
        case 75: "Heavy snow"
        case 77: "Snow grains"
        case 80, 81: "Showers"
        case 82: "Heavy showers"
        case 85, 86: "Snow showers"
        case 95: "Thunderstorm"
        case 96, 99: "Thunderstorm with hail"
        default: "Unknown"
        }
    }

    public func symbol(isDay: Bool = true) -> String {
        switch code {
        case 0: isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51, 53, 55, 56, 57: "cloud.drizzle.fill"
        case 61, 63, 66, 67, 80, 81: "cloud.rain.fill"
        case 65, 82: "cloud.heavyrain.fill"
        case 71, 73, 75, 77, 85, 86: "cloud.snow.fill"
        case 95, 96, 99: "cloud.bolt.rain.fill"
        default: "questionmark.circle"
        }
    }

    public var isWet: Bool { (51...99).contains(code) }
}

/// One forecast for one place, as shown on Home and the standby screens.
public struct WeatherReport: Codable, Hashable, Sendable {
    public struct Hour: Codable, Hashable, Sendable {
        public var time: Date
        public var temperature: Double
        public var code: Int
        public var precipitationChance: Int?
    }

    public struct Day: Codable, Hashable, Sendable {
        public var date: Date
        public var code: Int
        public var high: Double
        public var low: Double
        public var sunrise: Date?
        public var sunset: Date?
        public var precipitationChance: Int?
    }

    public var fetchedAt: Date
    public var unit: TemperatureUnit
    public var timeZoneIdentifier: String?
    public var temperature: Double
    public var feelsLike: Double?
    public var code: Int
    public var isDay: Bool
    public var windSpeed: Double?
    public var humidity: Int?
    public var hours: [Hour]
    public var days: [Day]

    public var condition: WeatherCondition { WeatherCondition(code: code) }

    /// The coming hours, starting with the current one.
    public func upcomingHours(from now: Date, count: Int = 12) -> [Hour] {
        let start = now.addingTimeInterval(-3600)
        return Array(hours.filter { $0.time > start }.prefix(count))
    }

    public func today(_ now: Date, calendar: Calendar = .current) -> Day? {
        days.first { calendar.isDate($0.date, inSameDayAs: now) } ?? days.first
    }

    /// A report older than this is refreshed when shown.
    public static let freshFor: TimeInterval = 30 * 60
    /// Older than this, it is shown as out of date.
    public static let staleAfter: TimeInterval = 6 * 3600

    public func isFresh(at now: Date) -> Bool { now.timeIntervalSince(fetchedAt) < Self.freshFor }
    public func isStale(at now: Date) -> Bool { now.timeIntervalSince(fetchedAt) > Self.staleAfter }

    /// Today and the days after it, at most `count`.
    public func upcomingDays(from now: Date, count: Int = 5, calendar: Calendar = .current) -> [Day] {
        Array(days.filter { calendar.isDate($0.date, inSameDayAs: now) || $0.date > now }.prefix(count))
    }

    /// The lowest low and the highest high of `days`, for drawing each day's range on one scale.
    public static func span(of days: [Day]) -> ClosedRange<Double>? {
        guard let low = days.map(\.low).min(), let high = days.map(\.high).max(), low <= high else { return nil }
        return low...high
    }

    /// The first of the coming hours (within `hours`) when rain or snow is likely: a wet sky
    /// code with a chance of at least 50 %, or no chance given.
    public func nextWetHour(from now: Date, within hours: Int = 12) -> Hour? {
        upcomingHours(from: now, count: hours).first { hour in
            WeatherCondition(code: hour.code).isWet && (hour.precipitationChance ?? 100) >= 50
        }
    }
}

/// Open-Meteo (open-meteo.com): free, no key, no account. Only rounded coordinates are sent.
public enum OpenMeteo {
    public static let forecastHost = "api.open-meteo.com"
    public static let geocodingHost = "geocoding-api.open-meteo.com"

    public static func forecastURL(for place: Place, unit: TemperatureUnit) -> URL? {
        let point = place.coarse
        var components = URLComponents()
        components.scheme = "https"
        components.host = forecastHost
        components.path = "/v1/forecast"
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.2f", point.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.2f", point.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m,relative_humidity_2m"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,precipitation_probability_max"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "6"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "temperature_unit", value: unit.rawValue),
        ]
        return components.url
    }

    public static func searchURL(for name: String, language: String = "en") -> URL? {
        let query = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = geocodingHost
        components.path = "/v1/search"
        components.queryItems = [
            URLQueryItem(name: "name", value: String(query.prefix(80))),
            URLQueryItem(name: "count", value: "10"),
            URLQueryItem(name: "language", value: language),
            URLQueryItem(name: "format", value: "json"),
        ]
        return components.url
    }

    private struct ForecastResponse: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double?
            let apparent_temperature: Double?
            let weather_code: Int?
            let is_day: Int?
            let wind_speed_10m: Double?
            let relative_humidity_2m: Double?
        }
        struct Hourly: Decodable {
            let time: [Double]
            let temperature_2m: [Double?]?
            let weather_code: [Int?]?
            let precipitation_probability: [Double?]?
        }
        struct Daily: Decodable {
            let time: [Double]
            let weather_code: [Int?]?
            let temperature_2m_max: [Double?]?
            let temperature_2m_min: [Double?]?
            let sunrise: [Double?]?
            let sunset: [Double?]?
            let precipitation_probability_max: [Double?]?
        }
        let timezone: String?
        let current: Current?
        let hourly: Hourly?
        let daily: Daily?
    }

    public enum ParseError: Error, Equatable { case unreadable, missingCurrent }

    public static func parseForecast(_ data: Data, unit: TemperatureUnit, fetchedAt: Date) throws -> WeatherReport {
        guard let response = try? JSONDecoder().decode(ForecastResponse.self, from: data) else { throw ParseError.unreadable }
        guard let current = response.current, let temperature = current.temperature_2m else { throw ParseError.missingCurrent }
        var hours: [WeatherReport.Hour] = []
        if let hourly = response.hourly {
            for (index, time) in hourly.time.enumerated() {
                guard let temp = hourly.temperature_2m?[safe: index] ?? nil else { continue }
                let code = (hourly.weather_code?[safe: index] ?? nil) ?? 0
                let chance = (hourly.precipitation_probability?[safe: index] ?? nil).map { Int($0.rounded()) }
                hours.append(.init(time: Date(timeIntervalSince1970: time), temperature: temp, code: code, precipitationChance: chance))
            }
        }
        var days: [WeatherReport.Day] = []
        if let daily = response.daily {
            for (index, time) in daily.time.enumerated() {
                guard let high = daily.temperature_2m_max?[safe: index] ?? nil,
                      let low = daily.temperature_2m_min?[safe: index] ?? nil else { continue }
                days.append(.init(date: Date(timeIntervalSince1970: time),
                                  code: (daily.weather_code?[safe: index] ?? nil) ?? 0,
                                  high: high, low: low,
                                  sunrise: (daily.sunrise?[safe: index] ?? nil).map { Date(timeIntervalSince1970: $0) },
                                  sunset: (daily.sunset?[safe: index] ?? nil).map { Date(timeIntervalSince1970: $0) },
                                  precipitationChance: (daily.precipitation_probability_max?[safe: index] ?? nil).map { Int($0.rounded()) }))
            }
        }
        return WeatherReport(fetchedAt: fetchedAt, unit: unit, timeZoneIdentifier: response.timezone, temperature: temperature,
                             feelsLike: current.apparent_temperature, code: current.weather_code ?? 0,
                             isDay: (current.is_day ?? 1) == 1, windSpeed: current.wind_speed_10m,
                             humidity: current.relative_humidity_2m.map { Int($0.rounded()) }, hours: hours, days: days)
    }

    private struct SearchResponse: Decodable {
        struct Result: Decodable {
            let id: Int?
            let name: String
            let latitude: Double
            let longitude: Double
            let country: String?
            let admin1: String?
        }
        let results: [Result]?
    }

    public static func parseSearch(_ data: Data) throws -> [Place] {
        guard let response = try? JSONDecoder().decode(SearchResponse.self, from: data) else { throw ParseError.unreadable }
        return (response.results ?? []).compactMap { result in
            let detail = [result.admin1, result.country].compactMap { $0 }.filter { !$0.isEmpty && $0 != result.name }
            let place = Place(id: result.id.map { "om-\($0)" } ?? UUID().uuidString, name: result.name,
                              detail: detail.isEmpty ? nil : detail.joined(separator: ", "),
                              latitude: result.latitude, longitude: result.longitude)
            return place.isValid ? place : nil
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
