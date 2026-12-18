import Foundation

/// A trip by public transport from door to door: the walk to the first stop, the connection
/// and the walk from the last stop.
public struct TransitItinerary: Hashable, Sendable, Identifiable {
    public var connection: TransitConnection
    /// Seconds on foot to the first stop and from the last one.
    public var walkToStop: TimeInterval
    public var walkFromStop: TimeInterval

    public init(connection: TransitConnection, walkToStop: TimeInterval, walkFromStop: TimeInterval) {
        self.connection = connection
        self.walkToStop = walkToStop
        self.walkFromStop = walkFromStop
    }

    public var id: String { connection.id }
    /// When to set off to catch it, live delays included.
    public var leaveAt: Date { connection.departure.best.addingTimeInterval(-walkToStop) }
    public var arriveAt: Date { connection.arrival.best.addingTimeInterval(walkFromStop) }
    public var duration: TimeInterval { arriveAt.timeIntervalSince(leaveAt) }
}

/// Why no trip by public transport is shown.
public enum TransitPlanProblem: Error, Equatable, Sendable, LocalizedError {
    case shortWalk, noStopsNearStart, noStopsNearDestination, noConnections

    public var errorDescription: String? {
        switch self {
        case .shortWalk: "It is only a few minutes on foot."
        case .noStopsNearStart: "No stops within walking distance of where you are. Connections come from the Swiss timetable."
        case .noStopsNearDestination: "No stops within walking distance of this place. Connections come from the Swiss timetable."
        case .noConnections: "No connections found for the next hours."
        }
    }
}

/// One question to the timetable: trips between two stops, leaving once the walk to the
/// first one is done.
public struct TransitRequest: Hashable, Sendable {
    public var from: TransitStop
    public var to: TransitStop
    public var query: TransitQuery

    public init(from: TransitStop, to: TransitStop, query: TransitQuery) {
        self.from = from
        self.to = to
        self.query = query
    }
}

/// Finds door-to-door trips from where the user is to a point on the map with the Swiss
/// timetable: the stops within walking distance at both ends are asked about, and of all the
/// connections between them the ones worth taking are kept.
public enum TransitItineraryPlanner {
    /// Closer than this, the way is walked.
    public static let shortWalk = 400.0

    /// The questions for a trip: every pair of the nearest stops at both ends (two each, so at
    /// most four), nearest first.
    public static func requests(from origin: GeoPoint, to destination: GeoPoint, startStops: [TransitStop],
                                endStops: [TransitStop], now: Date) throws(TransitPlanProblem) -> [TransitRequest] {
        guard origin.distance(to: destination) >= shortWalk else { throw .shortWalk }
        let starts = candidates(startStops, near: origin)
        guard !starts.isEmpty else { throw .noStopsNearStart }
        let ends = candidates(endStops, near: destination)
        guard !ends.isEmpty else { throw .noStopsNearDestination }
        var requests: [TransitRequest] = []
        for start in starts {
            guard let point = start.point else { continue }
            let leave = now.addingTimeInterval(walkSeconds(origin, point))
            for end in ends where end.id != start.id {
                requests.append(TransitRequest(from: start, to: end, query: TransitQuery(time: leave, isArrivalTime: false)))
            }
        }
        guard !requests.isEmpty else { throw .shortWalk }
        return requests
    }

    /// Where the stops of both ends are, for connections that list a stop without coordinates.
    public static func stopPoints(_ stops: [TransitStop]) -> [String: GeoPoint] {
        var points: [String: GeoPoint] = [:]
        for stop in stops { if let point = stop.point, points[stop.id] == nil { points[stop.id] = point } }
        return points
    }

    /// 4.5 km/h along streets about 30 % longer than the straight line.
    public static let walkingSpeed = 1.25
    public static let detour = 1.3
    /// How far anyone is asked to walk to a stop, in metres.
    public static let maxWalk = 1_500.0

    /// Seconds on foot from `a` to `b`, in whole minutes.
    public static func walkSeconds(_ a: GeoPoint, _ b: GeoPoint) -> TimeInterval {
        (a.distance(to: b) * detour / walkingSpeed / 60).rounded(.up) * 60
    }

    /// The stops worth asking about at one end: the nearest within walking distance.
    public static func candidates(_ stops: [TransitStop], near point: GeoPoint, limit: Int = 2) -> [TransitStop] {
        Array(stops.compactMap { stop in stop.point.map { (stop, $0.distance(to: point)) } }
            .filter { $0.1 <= maxWalk }
            .sorted { $0.1 < $1.1 }
            .prefix(limit)
            .map(\.0))
    }

    /// Door-to-door trips from the connections found between the candidate stops. Kept: the
    /// ones still within reach (setting off no more than a minute ago) that no other trip
    /// beats by leaving later and arriving no later; in the order to set off, at most `limit`.
    /// `stopPoints` places stops whose connection data has no coordinates.
    public static func itineraries(_ connections: [TransitConnection], from origin: GeoPoint, to destination: GeoPoint,
                                   stopPoints: [String: GeoPoint] = [:], now: Date, limit: Int = 5) -> [TransitItinerary] {
        var seen = Set<String>()
        let trips: [TransitItinerary] = connections.compactMap { original in
            // For door-to-door results walk directly to the boarding stop and from the alighting stop.
            // Keep provider walking transfers between rides. Saved station-to-station trips stay intact.
            guard let start = original.legs.firstIndex(where: { !$0.isWalk }),
                  let end = original.legs.lastIndex(where: { !$0.isWalk }) else { return nil }
            let board = original.legs[start]
            let exit = original.legs[end]
            var connection = original
            connection.legs = Array(original.legs[start...end])
            if original.from.id != board.from.id || start > 0 {
                connection.from = board.from
                connection.departure = board.departure
                connection.platform = board.platform
            }
            if original.to.id != exit.to.id || end < original.legs.count - 1 {
                connection.to = exit.to
                connection.arrival = exit.arrival
            }
            guard let first = stopPoints[connection.from.id] ?? connection.from.point ?? board.from.point,
                  let last = stopPoints[connection.to.id] ?? connection.to.point ?? exit.to.point,
                  first.distance(to: origin) <= maxWalk, last.distance(to: destination) <= maxWalk,
                  connection.arrival.best > connection.departure.best, seen.insert(connection.id).inserted else { return nil }
            return TransitItinerary(connection: connection, walkToStop: walkSeconds(origin, first),
                                    walkFromStop: walkSeconds(last, destination))
        }
        let reachable = trips.filter { $0.leaveAt >= now.addingTimeInterval(-60) }
        let kept = reachable.filter { trip in
            // Keep a shorter walk even when a long walk saves a minute.
            !reachable.contains { other in
                other.id != trip.id && other.leaveAt >= trip.leaveAt && other.arriveAt <= trip.arriveAt
                    && other.walkToStop + other.walkFromStop <= trip.walkToStop + trip.walkFromStop + 60
                    && (other.leaveAt > trip.leaveAt || other.arriveAt < trip.arriveAt)
            }
        }
        let practical = kept.filter { trip in
            !kept.contains { other in
                other.leaveAt >= trip.leaveAt.addingTimeInterval(-120)
                    && other.arriveAt <= trip.arriveAt.addingTimeInterval(180)
                    && other.walkFromStop + 300 < trip.walkFromStop
                    && other.walkToStop <= trip.walkToStop + 120
            }
        }
        return Array(practical.sorted { ($0.leaveAt, $0.arriveAt, $0.id) < ($1.leaveAt, $1.arriveAt, $1.id) }.prefix(limit))
    }
}
