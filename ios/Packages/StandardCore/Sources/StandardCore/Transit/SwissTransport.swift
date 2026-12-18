import Foundation

/// transport.opendata.ch: the free Swiss public transport API (timetable data of the Swiss
/// operators, with live forecasts where they exist). No key, no account. Only the stops and
/// the time of a query are sent.
public enum SwissTransport {
    public static let host = "transport.opendata.ch"

    public static func stopSearchURL(_ query: String) -> URL? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else { return nil }
        return url("/v1/locations", [URLQueryItem(name: "query", value: String(text.prefix(80))), URLQueryItem(name: "type", value: "station")])
    }

    /// Stops near a point (rounded to about 100 m).
    public static func nearbyStopsURL(latitude: Double, longitude: Double) -> URL? {
        url("/v1/locations", [URLQueryItem(name: "x", value: String(format: "%.3f", latitude)),
                              URLQueryItem(name: "y", value: String(format: "%.3f", longitude)),
                              URLQueryItem(name: "type", value: "station")])
    }

    public static func connectionsURL(from: TransitStop, to: TransitStop, query: TransitQuery, limit: Int = 4, page: Int = 0,
                                      timeZone: TimeZone = TimeZone(identifier: "Europe/Zurich")!) -> URL? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: query.time)
        let date = String(format: "%04d-%02d-%02d", c.year ?? 2000, c.month ?? 1, c.day ?? 1)
        let time = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        return url("/v1/connections", [
            URLQueryItem(name: "from", value: from.id),
            URLQueryItem(name: "to", value: to.id),
            URLQueryItem(name: "date", value: date),
            URLQueryItem(name: "time", value: time),
            URLQueryItem(name: "isArrivalTime", value: query.isArrivalTime ? "1" : "0"),
            URLQueryItem(name: "limit", value: String(min(max(limit, 1), 16))),
            URLQueryItem(name: "page", value: String(min(10, max(-10, page)))),
        ])
    }

    private static func url(_ path: String, _ items: [URLQueryItem]) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        components.queryItems = items
        return components.url
    }

    // MARK: Parsing

    private struct Coordinate: Decodable {
        let x: Double?
        let y: Double?
    }

    private struct Station: Decodable {
        let id: String?
        let name: String?
        let coordinate: Coordinate?

        var stop: TransitStop? {
            guard let id, !id.isEmpty, let name, !name.isEmpty else { return nil }
            // In this API x is the latitude and y the longitude.
            return TransitStop(id: id, name: name, latitude: coordinate?.x, longitude: coordinate?.y)
        }
    }

    private struct Prognosis: Decodable {
        let platform: String?
        let arrival: String?
        let departure: String?
    }

    private struct Checkpoint: Decodable {
        let station: Station?
        let arrival: String?
        let arrivalTimestamp: Double?
        let departure: String?
        let departureTimestamp: Double?
        let delay: Int?
        let platform: String?
        let prognosis: Prognosis?

        func time(departure isDeparture: Bool) -> TransitTime? {
            let plannedStamp = isDeparture ? departureTimestamp : arrivalTimestamp
            let plannedText = isDeparture ? departure : arrival
            guard let planned = plannedStamp.map({ Date(timeIntervalSince1970: $0) }) ?? plannedText.flatMap(SwissTransport.date) else { return nil }
            var expected = (isDeparture ? prognosis?.departure : prognosis?.arrival).flatMap(SwissTransport.date)
            if expected == nil, let delay, delay != 0 { expected = planned.addingTimeInterval(TimeInterval(delay * 60)) }
            if let e = expected, abs(e.timeIntervalSince(planned)) < 1 { expected = planned }
            return TransitTime(planned: planned, expected: expected)
        }

        var livePlatform: String? { prognosis?.platform ?? platform }
    }

    private struct Journey: Decodable {
        let name: String?
        let category: String?
        let number: String?
        let to: String?
        let passList: [Checkpoint]?
    }

    private struct Section: Decodable {
        let journey: Journey?
        let departure: Checkpoint?
        let arrival: Checkpoint?
    }

    private struct Connection: Decodable {
        let from: Checkpoint?
        let to: Checkpoint?
        let transfers: Int?
        let sections: [Section]?
    }

    private struct ConnectionsResponse: Decodable {
        let connections: [Connection]?
    }

    private struct LocationsResponse: Decodable {
        let stations: [Station]?
    }

    public enum ParseError: Error, Equatable { case unreadable }

    public static func parseStops(_ data: Data) throws -> [TransitStop] {
        guard let response = try? JSONDecoder().decode(LocationsResponse.self, from: data) else { throw ParseError.unreadable }
        var seen = Set<String>()
        return (response.stations ?? []).compactMap(\.stop).filter { seen.insert($0.id).inserted }
    }

    public static func parseConnections(_ data: Data) throws -> [TransitConnection] {
        guard let response = try? JSONDecoder().decode(ConnectionsResponse.self, from: data) else { throw ParseError.unreadable }
        return (response.connections ?? []).compactMap { connection in
            guard let fromStop = connection.from?.station?.stop, let toStop = connection.to?.station?.stop,
                  let departure = connection.from?.time(departure: true), let arrival = connection.to?.time(departure: false) else { return nil }
            let legs: [TransitLeg] = (connection.sections ?? []).compactMap { section in
                guard let start = section.departure, let end = section.arrival,
                      let a = start.station?.stop, let b = end.station?.stop,
                      let dep = start.time(departure: true), let arr = end.time(departure: false) else { return nil }
                guard let journey = section.journey else {
                    return TransitLeg(line: nil, category: nil, direction: nil, from: a, to: b, departure: dep, arrival: arr,
                                      platform: nil, isWalk: true)
                }
                var seen = Set<String>()
                let stops = (journey.passList ?? []).compactMap { $0.station?.stop }.filter { seen.insert($0.id).inserted }
                // Station complexes may include a street stop and rail platforms under different IDs.
                // Only use pass-list endpoints that belong to this section at these times.
                let first = journey.passList?.first
                let last = journey.passList?.last
                let boarding = first?.time(departure: true)?.planned == dep.planned ? first?.station?.stop : nil
                let exit = last?.time(departure: false)?.planned == arr.planned ? last?.station?.stop : nil
                return TransitLeg(line: lineName(journey), category: journey.category, direction: journey.to,
                                  from: boarding ?? a, to: exit ?? b, departure: dep, arrival: arr,
                                  platform: first?.station?.stop?.id == boarding?.id && boarding != nil
                                    ? first?.livePlatform ?? start.livePlatform : start.livePlatform, stops: stops)
            }
            // A missing ride must never turn into an unannounced walking transfer.
            guard legs.filter({ !$0.isWalk }).count == (connection.sections ?? []).filter({ $0.journey != nil }).count,
                  arrival.best > departure.best else { return nil }
            return TransitConnection(from: fromStop, to: toStop, departure: departure, arrival: arrival,
                                     platform: connection.from?.livePlatform, transfers: connection.transfers ?? max(0, legs.filter { !$0.isWalk }.count - 1),
                                     legs: legs)
        }
    }

    /// "B 31" from category and number; the journey name otherwise ("IC 1 721" → "IC 1").
    private static func lineName(_ journey: Journey) -> String? {
        if let category = journey.category, let number = journey.number, !number.isEmpty {
            return number.hasPrefix(category) ? number : "\(category) \(number)"
        }
        guard let name = journey.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return journey.category }
        let parts = name.split(separator: " ")
        return parts.count >= 3 ? parts.prefix(2).joined(separator: " ") : name
    }

    static func date(_ text: String) -> Date? {
        for format in ["yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ssZZZZZ"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}
