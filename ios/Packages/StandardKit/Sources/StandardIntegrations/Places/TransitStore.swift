import Foundation
import Observation
import StandardCore
import StandardData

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
