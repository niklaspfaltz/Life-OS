import Foundation
import Testing
@testable import StandardCore

@Suite struct WeatherTests {
    let zurich = Place(name: "Zurich", latitude: 47.376_887, longitude: 8.541_694)

    @Test func forecastURLSendsOnlyRoundedCoordinates() throws {
        let url = try #require(OpenMeteo.forecastURL(for: zurich, unit: .celsius))
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(url.host == "api.open-meteo.com")
        #expect(url.scheme == "https")
        #expect(items.first { $0.name == "latitude" }?.value == "47.38")
        #expect(items.first { $0.name == "longitude" }?.value == "8.54")
        #expect(items.first { $0.name == "temperature_unit" }?.value == "celsius")
        #expect(!url.absoluteString.contains("47.3768"))
    }

    @Test func searchNeedsTwoCharacters() {
        #expect(OpenMeteo.searchURL(for: " z ") == nil)
        #expect(OpenMeteo.searchURL(for: "Bern")?.host == "geocoding-api.open-meteo.com")
    }

    @Test func parsesForecastWithGaps() throws {
        let json = """
        {"timezone":"Europe/Zurich","current":{"time":1765440000,"temperature_2m":3.4,"apparent_temperature":0.9,"weather_code":61,"is_day":0,"wind_speed_10m":12.5,"relative_humidity_2m":88},
         "hourly":{"time":[1765440000,1765443600,1765447200],"temperature_2m":[3.4,null,2.8],"weather_code":[61,63,null],"precipitation_probability":[80,null,40]},
         "daily":{"time":[1765407600,1765494000],"weather_code":[61,3],"temperature_2m_max":[5.1,6.0],"temperature_2m_min":[1.2,null],"sunrise":[1765436400,null],"sunset":[1765466000,null],"precipitation_probability_max":[90,10]}}
        """
        let report = try OpenMeteo.parseForecast(Data(json.utf8), unit: .celsius, fetchedAt: Date(timeIntervalSince1970: 1_765_440_100))
        #expect(report.temperature == 3.4)
        #expect(report.isDay == false)
        #expect(report.condition.title == "Light rain")
        #expect(report.condition.symbol(isDay: false) == "cloud.rain.fill")
        #expect(report.hours.count == 2)
        #expect(report.hours[1].code == 0)
        #expect(report.hours[1].precipitationChance == 40)
        #expect(report.days.count == 1)
        #expect(report.days[0].sunrise == Date(timeIntervalSince1970: 1_765_436_400))
        #expect(report.humidity == 88)
    }

    @Test func rejectsResponsesWithoutCurrentWeather() {
        #expect(throws: OpenMeteo.ParseError.missingCurrent) {
            try OpenMeteo.parseForecast(Data("{\"timezone\":\"UTC\"}".utf8), unit: .celsius, fetchedAt: Date())
        }
        #expect(throws: OpenMeteo.ParseError.unreadable) {
            try OpenMeteo.parseForecast(Data("<html>".utf8), unit: .celsius, fetchedAt: Date())
        }
    }

    @Test func parsesSearchResults() throws {
        let json = """
        {"results":[{"id":2657896,"name":"Zürich","latitude":47.36667,"longitude":8.55,"country":"Switzerland","admin1":"Zurich"},
                    {"id":1,"name":"Broken","latitude":123,"longitude":0}]}
        """
        let places = try OpenMeteo.parseSearch(Data(json.utf8))
        #expect(places.count == 1)
        #expect(places[0].id == "om-2657896")
        #expect(places[0].detail == "Zurich, Switzerland")
        #expect(try OpenMeteo.parseSearch(Data("{}".utf8)).isEmpty)
    }

    @Test func freshnessAndUpcomingHours() {
        let start = Date(timeIntervalSince1970: 1_765_440_000)
        let hours = (0..<30).map { WeatherReport.Hour(time: start.addingTimeInterval(Double($0) * 3600), temperature: Double($0), code: 0, precipitationChance: nil) }
        let report = WeatherReport(fetchedAt: start, unit: .celsius, timeZoneIdentifier: nil, temperature: 1, feelsLike: nil, code: 0,
                                   isDay: true, windSpeed: nil, humidity: nil, hours: hours, days: [])
        #expect(report.isFresh(at: start.addingTimeInterval(600)))
        #expect(!report.isFresh(at: start.addingTimeInterval(3600)))
        #expect(report.isStale(at: start.addingTimeInterval(7 * 3600)))
        let upcoming = report.upcomingHours(from: start.addingTimeInterval(5 * 3600 + 1800), count: 4)
        #expect(upcoming.map(\.temperature) == [5, 6, 7, 8])
    }

    @Test func distanceBetweenPlaces() {
        let bern = Place(name: "Bern", latitude: 46.948, longitude: 7.4474)
        let km = zurich.distance(to: bern) / 1000
        #expect(km > 90 && km < 100)
    }
}
