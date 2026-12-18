import Foundation

/// A stop or station of public transport.
public struct TransitStop: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var latitude: Double?
    public var longitude: Double?

    public init(id: String, name: String, latitude: Double? = nil, longitude: Double? = nil) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// A planned time with the live forecast, if the operator published one.
public struct TransitTime: Codable, Hashable, Sendable {
    public var planned: Date
    public var expected: Date?

    public init(planned: Date, expected: Date? = nil) {
        self.planned = planned
        self.expected = expected
    }

    /// When it really happens as far as anyone knows.
    public var best: Date { expected ?? planned }
    /// Whole minutes late (negative when early); nil without a live forecast.
    public var delayMinutes: Int? {
        guard let expected else { return nil }
        return Int((expected.timeIntervalSince(planned) / 60).rounded())
    }
}

/// One ride (or a walk) within a connection.
public struct TransitLeg: Codable, Hashable, Sendable {
    /// "B 31", "S 12", "IC 1"; nil for a walk.
    public var line: String?
    /// "B" bus, "T" tram, "S" S-Bahn, "IC"… as the operator names it.
    public var category: String?
    /// Final stop of the vehicle ("Hegibachplatz").
    public var direction: String?
    public var from: TransitStop
    public var to: TransitStop
    public var departure: TransitTime
    public var arrival: TransitTime
    public var platform: String?
    public var isWalk: Bool
    /// The stops the vehicle calls at, from `from` to `to` (both included) when the operator
    /// lists them: for the line on the map and the number of stops.
    public var stops: [TransitStop]

    public init(line: String?, category: String?, direction: String?, from: TransitStop, to: TransitStop,
                departure: TransitTime, arrival: TransitTime, platform: String?, isWalk: Bool = false,
                stops: [TransitStop] = []) {
        self.line = line
        self.category = category
        self.direction = direction
        self.from = from
        self.to = to
        self.departure = departure
        self.arrival = arrival
        self.platform = platform
        self.isWalk = isWalk
        self.stops = stops
    }

    private enum CodingKeys: String, CodingKey {
        case line, category, direction, from, to, departure, arrival, platform, isWalk, stops
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        line = try c.decodeIfPresent(String.self, forKey: .line)
        category = try c.decodeIfPresent(String.self, forKey: .category)
        direction = try c.decodeIfPresent(String.self, forKey: .direction)
        from = try c.decode(TransitStop.self, forKey: .from)
        to = try c.decode(TransitStop.self, forKey: .to)
        departure = try c.decode(TransitTime.self, forKey: .departure)
        arrival = try c.decode(TransitTime.self, forKey: .arrival)
        platform = try c.decodeIfPresent(String.self, forKey: .platform)
        isWalk = try c.decodeIfPresent(Bool.self, forKey: .isWalk) ?? false
        stops = try c.decodeIfPresent([TransitStop].self, forKey: .stops) ?? []
    }

    /// Stops ridden: 3 when the vehicle calls at two stops in between. nil without the list.
    public var stopCount: Int? { stops.count >= 2 ? stops.count - 1 : nil }

    public var symbol: String { Self.symbol(category: category, isWalk: isWalk) }

    /// An SF Symbol for a vehicle of this category (or for walking).
    public static func symbol(category: String?, isWalk: Bool = false) -> String {
        if isWalk { return "figure.walk" }
        switch (category ?? "").uppercased() {
        case "B", "BUS", "NFB", "KB", "EXB", "NB": return "bus.fill"
        case "T", "TRAM", "NFT": return "tram.fill"
        case "BAT", "FAE", "SHIP": return "ferry.fill"
        case "M", "METRO": return "tram.tunnel.fill"
        case "FUN", "GB", "PB", "SL", "CC": return "cablecar.fill"
        default: return "train.side.front.car"
        }
    }
}

public struct TransitConnection: Codable, Hashable, Sendable, Identifiable {
    public var from: TransitStop
    public var to: TransitStop
    public var departure: TransitTime
    public var arrival: TransitTime
    public var platform: String?
    public var transfers: Int
    public var legs: [TransitLeg]

    public init(from: TransitStop, to: TransitStop, departure: TransitTime, arrival: TransitTime, platform: String?,
                transfers: Int, legs: [TransitLeg]) {
        self.from = from
        self.to = to
        self.departure = departure
        self.arrival = arrival
        self.platform = platform
        self.transfers = transfers
        self.legs = legs
    }

    public var id: String {
        let path = legs.map { "\($0.from.id)-\($0.line ?? "walk")-\($0.to.id)" }.joined(separator: "/")
        return "\(from.id)-\(to.id)-\(departure.planned.timeIntervalSince1970)-\(arrival.planned.timeIntervalSince1970)-\(path)"
    }

    /// The first ride, for the "B 31 → Hegibachplatz" line.
    public var firstRide: TransitLeg? { legs.first { !$0.isWalk } }
    public var duration: TimeInterval { arrival.best.timeIntervalSince(departure.best) }
    public var lines: [String] { legs.compactMap(\.line) }
}

/// A saved trip, optionally tied to calendar entries: "after football, bus home".
public struct TransitRoute: Codable, Hashable, Sendable, Identifiable {
    public enum Timing: String, Codable, CaseIterable, Sendable {
        /// Leave after a matching calendar entry ends.
        case afterEvent
        /// Arrive before a matching calendar entry starts.
        case beforeEvent
        /// Just the next connections from now.
        case now
    }

    public var id: UUID
    public var name: String
    public var from: TransitStop
    public var to: TransitStop
    public var timing: Timing
    /// Calendar entries whose title contains this (case and accents ignored), e.g. "Fussball".
    public var eventKeyword: String
    /// Minutes to walk between the place of the entry and the stop.
    public var walkMinutes: Int

    public init(id: UUID = UUID(), name: String, from: TransitStop, to: TransitStop, timing: Timing = .now,
                eventKeyword: String = "", walkMinutes: Int = 5) {
        self.id = id
        self.name = name
        self.from = from
        self.to = to
        self.timing = timing
        self.eventKeyword = eventKeyword
        self.walkMinutes = walkMinutes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        from = try c.decode(TransitStop.self, forKey: .from)
        to = try c.decode(TransitStop.self, forKey: .to)
        timing = (try? c.decodeIfPresent(Timing.self, forKey: .timing)) ?? nil ?? .now
        eventKeyword = (try? c.decodeIfPresent(String.self, forKey: .eventKeyword)) ?? nil ?? ""
        walkMinutes = (try? c.decodeIfPresent(Int.self, forKey: .walkMinutes)) ?? nil ?? 5
    }

    public func matches(_ event: AgendaEvent) -> Bool {
        let keyword = eventKeyword.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty, !event.isAllDay else { return false }
        let needle = Self.fold(keyword)
        return !needle.isEmpty && Self.fold(event.title).contains(needle)
    }

    /// Lower case without accents, and "ß" as "ss", so "Fußball" matches "Fussball".
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "ß", with: "ss")
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }
}

/// When to look for connections for a route.
public struct TransitQuery: Hashable, Sendable {
    public var time: Date
    /// true: arrive by `time`; false: depart after `time`.
    public var isArrivalTime: Bool
    /// The calendar entry the trip belongs to.
    public var event: AgendaEvent?

    public init(time: Date, isArrivalTime: Bool, event: AgendaEvent? = nil) {
        self.time = time
        self.isArrivalTime = isArrivalTime
        self.event = event
    }
}

public enum TransitPlanner {
    /// The trip to look up for `route` now: after the matching entry that ends next (or
    /// ended up to 45 minutes ago), before the matching entry that starts next, or simply now.
    /// nil when the route waits for an entry and none is coming in the next seven days.
    public static func query(for route: TransitRoute, events: [AgendaEvent], now: Date) -> TransitQuery? {
        let horizon = now.addingTimeInterval(7 * 24 * 3600)
        let walk = TimeInterval(route.walkMinutes * 60)
        switch route.timing {
        case .now:
            return TransitQuery(time: now, isArrivalTime: false)
        case .afterEvent:
            let candidates = events.filter { route.matches($0) && $0.end > now.addingTimeInterval(-45 * 60) && $0.end < horizon }
            guard let event = candidates.min(by: { $0.end < $1.end }) else { return nil }
            return TransitQuery(time: max(now, event.end.addingTimeInterval(walk)), isArrivalTime: false, event: event)
        case .beforeEvent:
            let candidates = events.filter { route.matches($0) && $0.start.addingTimeInterval(-walk) > now && $0.start < horizon }
            guard let event = candidates.min(by: { $0.start < $1.start }) else { return nil }
            return TransitQuery(time: event.start.addingTimeInterval(-walk), isArrivalTime: true, event: event)
        }
    }

    /// Deduct walking at the event end of the route only. A delayed arrival past
    /// the deadline or a departure before the walk finishes is unusable.
    public static func matchesTime(_ ride: TransitConnection, query: TransitQuery) -> Bool {
        guard ride.arrival.best > ride.departure.best else { return false }
        return query.isArrivalTime ? ride.arrival.best <= query.time : ride.departure.best >= query.time
    }

    /// Estimate travel spent on a linked event. Excludes spare time before or after the event.
    public static func plannedInterval(for route: TransitRoute, query: TransitQuery,
                                       connections: [TransitConnection]) -> DateInterval? {
        guard route.timing != .now, let event = query.event, route.matches(event) else { return nil }
        let walk = TimeInterval(route.walkMinutes * 60)
        let options = connections.filter { matchesTime($0, query: query) }
        if query.isArrivalTime {
            guard let ride = options.max(by: { $0.departure.best < $1.departure.best }) else { return nil }
            return DateInterval(start: ride.departure.best, end: ride.arrival.best.addingTimeInterval(walk))
        }
        guard let ride = options.min(by: { $0.departure.best < $1.departure.best }) else { return nil }
        return DateInterval(start: ride.departure.best.addingTimeInterval(-walk), end: ride.arrival.best)
    }

    /// Departures still within reach, ordered by the latest available time.
    public static func upcoming(_ connections: [TransitConnection], now: Date, limit: Int = 4) -> [TransitConnection] {
        Array(connections.filter { $0.departure.best > now.addingTimeInterval(-30) }
            .sorted { $0.departure.best < $1.departure.best }
            .prefix(limit))
    }

    /// "Leave in 7 min" text for a departure, from the moment you need to start walking.
    public static func minutesUntil(_ date: Date, now: Date) -> Int {
        Int((date.timeIntervalSince(now) / 60).rounded(.down))
    }
}
