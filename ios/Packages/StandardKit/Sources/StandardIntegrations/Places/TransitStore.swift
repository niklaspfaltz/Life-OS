import Foundation
import Observation
import StandardCore
import StandardData

/// Trips found for the map, with where their stops are.
public struct TransitPlan: Equatable, Sendable {
    public var itineraries: [TransitItinerary]
    public var stopPoints: [String: GeoPoint]

    public init(itineraries: [TransitItinerary], stopPoints: [String: GeoPoint]) {
        self.itineraries = itineraries
        self.stopPoints = stopPoints
    }
}

/// Live connections for the saved routes, from transport.opendata.ch. Fetched only while a
/// screen shows them; nothing runs in the background.
@MainActor
@Observable
public final class TransitStore {
    public struct RouteState: Equatable, Sendable {
        public var query: TransitQuery?
        public var connections: [TransitConnection] = []
        public var fetchedAt: Date?
        public var error: String?
        public var isLoading = false
    }

    public private(set) var states: [UUID: RouteState] = [:]

    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let fetcher: WebDataFetching

    public init(preferences: PreferencesStore, fetcher: WebDataFetching = URLSessionWebData()) {
        self.preferences = preferences
        self.fetcher = fetcher
    }

    public var routes: [TransitRoute] { preferences.transitRoutes }

    public func state(for route: TransitRoute) -> RouteState { states[route.id] ?? RouteState() }

    /// Refreshes one route: works out which trip it is about (from today's calendar) and asks
    /// for connections unless the last answer is under a minute old for the same trip.
    public func refresh(_ route: TransitRoute, events: [AgendaEvent], now: Date = Date(), force: Bool = false) async {
        var state = states[route.id] ?? RouteState()
        guard let query = TransitPlanner.query(for: route, events: events, now: now) else {
            state.query = nil
            state.connections = []
            state.error = nil
            states[route.id] = state
            return
        }
        let sameTrip = state.query?.event?.id == query.event?.id && state.query?.isArrivalTime == query.isArrivalTime
            && (route.timing != .now || abs((state.query?.time ?? .distantPast).timeIntervalSince(query.time)) < 120)
        if !force, sameTrip, let fetched = state.fetchedAt, now.timeIntervalSince(fetched) < 60, state.error == nil {
            states[route.id]?.connections = TransitPlanner.upcoming(state.connections, now: now, limit: 6)
            return
        }
        guard !state.isLoading, let url = SwissTransport.connectionsURL(from: route.from, to: route.to, query: query, limit: 5) else { return }
        state.isLoading = true
        state.query = query
        states[route.id] = state
        do {
            let data = try await fetcher.data(from: url)
            let connections = try SwissTransport.parseConnections(data)
            var done = states[route.id] ?? RouteState()
            done.query = query
            // For "arrive by", the operator lists trips ending before the time; keep their order.
            done.connections = query.isArrivalTime ? Array(connections.filter { $0.departure.best > now }.suffix(4))
                                                   : TransitPlanner.upcoming(connections, now: now, limit: 6)
            done.fetchedAt = now
            done.error = nil
            done.isLoading = false
            states[route.id] = done
        } catch {
            states[route.id]?.isLoading = false
            states[route.id]?.error = (error as? LocalizedError)?.errorDescription
                ?? "Connections could not be loaded. Check the connection and try again."
        }
    }

    public func refreshAll(events: [AgendaEvent], now: Date = Date()) async {
        for route in routes { await refresh(route, events: events, now: now) }
    }

    public func searchStops(_ text: String) async throws -> [TransitStop] {
        guard let url = SwissTransport.stopSearchURL(text) else { return [] }
        return try SwissTransport.parseStops(try await fetcher.data(from: url))
    }

    public func nearbyStops(latitude: Double, longitude: Double) async throws -> [TransitStop] {
        guard let url = SwissTransport.nearbyStopsURL(latitude: latitude, longitude: longitude) else { return [] }
        return try SwissTransport.parseStops(try await fetcher.data(from: url))
    }

    /// Door-to-door trips for the map: the stops near both ends (each point rounded to about
    /// 100 m), then up to four connection queries at once. Fails with a `TransitPlanProblem`
    /// when there is nothing to show, or with the first network error when every query failed.
    public func plan(from origin: GeoPoint, to destination: GeoPoint, now: Date = Date()) async throws -> TransitPlan {
        async let startStops = nearbyStops(latitude: origin.latitude, longitude: origin.longitude)
        async let endStops = nearbyStops(latitude: destination.latitude, longitude: destination.longitude)
        let (starts, ends) = try await (startStops, endStops)
        let requests = try TransitItineraryPlanner.requests(from: origin, to: destination, startStops: starts, endStops: ends, now: now)
        let urls = requests.compactMap { SwissTransport.connectionsURL(from: $0.from, to: $0.to, query: $0.query, limit: 4) }
        let fetcher = self.fetcher
        let answers = await withTaskGroup(of: Result<[TransitConnection], Error>.self) { group in
            for url in urls {
                group.addTask {
                    do { return .success(try SwissTransport.parseConnections(try await fetcher.data(from: url))) } catch { return .failure(error) }
                }
            }
            var answers: [Result<[TransitConnection], Error>] = []
            for await answer in group { answers.append(answer) }
            return answers
        }
        let connections = answers.flatMap { (try? $0.get()) ?? [] }
        let failures = answers.compactMap { answer -> Error? in
            if case .failure(let error) = answer { return error }
            return nil
        }
        if failures.count == answers.count, let first = failures.first { throw first }
        let stopPoints = TransitItineraryPlanner.stopPoints(starts + ends)
        let trips = TransitItineraryPlanner.itineraries(connections, from: origin, to: destination, stopPoints: stopPoints, now: now)
        guard !trips.isEmpty else { throw TransitPlanProblem.noConnections }
        return TransitPlan(itineraries: trips, stopPoints: stopPoints)
    }

    // MARK: Routes

    public func save(_ route: TransitRoute) {
        var routes = preferences.transitRoutes
        if let index = routes.firstIndex(where: { $0.id == route.id }) { routes[index] = route } else { routes.append(route) }
        preferences.transitRoutes = routes
        states[route.id] = nil
    }

    /// Callers confirm first; a route is the user's own setup.
    public func delete(_ route: TransitRoute) {
        preferences.transitRoutes.removeAll { $0.id == route.id }
        states[route.id] = nil
    }

    public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        var routes = preferences.transitRoutes
        let moving = source.sorted().map { routes[$0] }
        for index in source.sorted(by: >) { routes.remove(at: index) }
        let target = destination - source.filter { $0 < destination }.count
        routes.insert(contentsOf: moving, at: min(max(0, target), routes.count))
        preferences.transitRoutes = routes
    }
}
