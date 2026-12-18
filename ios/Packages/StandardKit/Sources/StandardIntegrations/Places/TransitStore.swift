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
        if let data = UserDefaults.standard.data(forKey: Self.historyKey),
           let saved = try? JSONDecoder().decode([Journey].self, from: data) {
            journeys = saved.filter { $0.interval.end > Date().addingTimeInterval(-8 * 86400) }
        }
    }

    public var routes: [TransitRoute] { preferences.transitRoutes }

    public func orderedRoutes(events: [AgendaEvent], now: Date) -> [TransitRoute] {
        func next(_ route: TransitRoute) -> Date {
            let state = self.state(for: route)
            guard let query = TransitPlanner.query(for: route, events: events, now: now) else { return .distantFuture }
            if query.event == state.query?.event, let departure = state.connections.first(where: { $0.departure.best >= now }) {
                return departure.departure.best
            }
            if state.query?.event == query.event && state.fetchedAt != nil { return .distantFuture }
            return query.time
        }
        return routes.map { ($0, next($0)) }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    // Keep just the expected time interval for a calendar-linked trip. No location history.
    private struct Journey: Codable {
        var route: UUID
        var eventStart: Date
        var interval: DateInterval
    }
    private static let historyKey = "travel.plannedIntervals"
    private var journeys: [Journey] = [] {
        didSet {
            if journeys.isEmpty { UserDefaults.standard.removeObject(forKey: Self.historyKey) }
            else { UserDefaults.standard.set(try? JSONEncoder().encode(journeys), forKey: Self.historyKey) }
        }
    }

    public func clearHistory() { journeys = []; states = [:] }

    public func plannedTravel(events: [AgendaEvent]) -> [DateInterval] {
        journeys.compactMap { journey in
            guard let route = routes.first(where: { $0.id == journey.route }),
                  events.contains(where: { $0.start == journey.eventStart && route.matches($0) }) else { return nil }
            return journey.interval
        }
    }

    private func remember(_ route: TransitRoute, query: TransitQuery, connections: [TransitConnection], now: Date) {
        guard let event = query.event else { return }
        guard let estimate = TransitPlanner.plannedInterval(for: route, query: query, connections: connections) else { return }
        var saved = journeys.filter { $0.interval.end > now.addingTimeInterval(-8 * 86400) }
        if let previous = saved.first(where: { $0.route == route.id && $0.eventStart == event.start }),
           previous.interval.start <= now || previous.interval == estimate { return }
        saved.removeAll { $0.route == route.id && $0.eventStart == event.start }
        saved.append(Journey(route: route.id, eventStart: event.start, interval: estimate))
        journeys = saved
    }

    /// A first visit in the evening may have missed the live card. Only use saved
    /// trip stops and timetable times here. Never send a calendar title or event address.
    public func recoverToday(events: [AgendaEvent], now: Date, calendar: Calendar) async {
        for route in routes where route.timing != .now {
            for event in events where route.matches(event) && calendar.isDate(event.start, inSameDayAs: now) {
                guard !Task.isCancelled, routes.contains(route) else { return }
                let walk = TimeInterval(route.walkMinutes * 60)
                let before = route.timing == .beforeEvent
                let at = before ? event.start.addingTimeInterval(-walk) : event.end.addingTimeInterval(walk)
                guard at <= now, !journeys.contains(where: { $0.route == route.id && $0.eventStart == event.start }) else { continue }
                let query = TransitQuery(time: at, isArrivalTime: before, event: event)
                guard let answers = try? await eventConnections(for: route, query: query),
                      !Task.isCancelled, routes.contains(route) else { continue }
                remember(route, query: query, connections: answers, now: now)
            }
        }
    }

    private func eventConnections(for route: TransitRoute, query: TransitQuery) async throws -> [TransitConnection] {
        let rides = try await connections(for: route, query: query)
        guard query.event != nil else { return rides }
        let matching = rides.filter { TransitPlanner.matchesTime($0, query: query) }
        if query.isArrivalTime && matching.isEmpty {
            // A delay can push every connection on the first page past the deadline.
            let earlier = try await connections(for: route, query: query, page: -1)
            return earlier.filter { TransitPlanner.matchesTime($0, query: query) }
        }
        return matching
    }

    public func connections(for route: TransitRoute, query: TransitQuery, page: Int = 0) async throws -> [TransitConnection] {
        guard let url = SwissTransport.connectionsURL(from: route.from, to: route.to, query: query, limit: 8, page: page)
        else { return [] }
        let data = try await fetcher.data(from: url)
        var ids = Set<String>()
        return try SwissTransport.parseConnections(data).filter { ids.insert($0.id).inserted }
            .sorted { $0.departure.best < $1.departure.best }
    }

    public func state(for route: TransitRoute) -> RouteState { states[route.id] ?? RouteState() }

    /// Refreshes one route: works out which trip it is about (from today's calendar) and asks
    /// for connections unless the last answer is under a minute old for the same trip.
    public func refresh(_ route: TransitRoute, events: [AgendaEvent], now: Date = Date(), force: Bool = false) async {
        var state = states[route.id] ?? RouteState()
        guard let query = TransitPlanner.query(for: route, events: events, now: now) else {
            state.isLoading = false
            state.fetchedAt = nil
            state.query = nil
            state.connections = []
            state.error = nil
            states[route.id] = state
            return
        }
        let sameTrip = state.query?.event == query.event && state.query?.isArrivalTime == query.isArrivalTime
            && (route.timing == .afterEvent || abs((state.query?.time ?? .distantPast).timeIntervalSince(query.time)) < 120)
        let ttl: TimeInterval = query.time.timeIntervalSince(now) > 3 * 3600 ? 900 : 60
        if !force, sameTrip, let fetched = state.fetchedAt, now.timeIntervalSince(fetched) < ttl, state.error == nil {
            states[route.id]?.connections = TransitPlanner.upcoming(state.connections, now: now, limit: 6)
            return
        }
        guard !state.isLoading || !sameTrip else { return }
        if !sameTrip { state.connections = []; state.fetchedAt = nil }
        state.isLoading = true
        state.query = query
        states[route.id] = state
        do {
            let answers = try await eventConnections(for: route, query: query)
            guard states[route.id]?.query == query, routes.contains(route) else { return }
            var done = states[route.id] ?? RouteState()
            let upcoming = TransitPlanner.upcoming(answers, now: now, limit: answers.count)
            done.connections = query.isArrivalTime ? Array(upcoming.suffix(4)) : Array(upcoming.prefix(4))
            remember(route, query: query, connections: done.connections, now: now)
            done.fetchedAt = now
            done.error = nil
            done.isLoading = false
            states[route.id] = done
        } catch {
            guard states[route.id]?.query == query else { return }
            states[route.id]?.isLoading = false
            guard !Task.isCancelled else { return }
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
    public func plan(from origin: GeoPoint, to destination: GeoPoint, now: Date = Date(), limit: Int = 5) async throws -> TransitPlan {
        async let startStops = nearbyStops(latitude: origin.latitude, longitude: origin.longitude)
        async let endStops = nearbyStops(latitude: destination.latitude, longitude: destination.longitude)
        let (starts, ends) = try await (startStops, endStops)
        let requests = try TransitItineraryPlanner.requests(from: origin, to: destination, startStops: starts, endStops: ends, now: now)
        let urls = requests.compactMap { SwissTransport.connectionsURL(from: $0.from, to: $0.to, query: $0.query, limit: min(limit + 2, 16)) }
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
        let trips = TransitItineraryPlanner.itineraries(connections, from: origin, to: destination, stopPoints: stopPoints, now: now, limit: limit)
        guard !trips.isEmpty else { throw TransitPlanProblem.noConnections }
        return TransitPlan(itineraries: trips, stopPoints: stopPoints)
    }

    // MARK: Routes

    public func save(_ route: TransitRoute) {
        var routes = preferences.transitRoutes
        if let index = routes.firstIndex(where: { $0.id == route.id }) { routes[index] = route } else { routes.append(route) }
        preferences.transitRoutes = routes
        journeys.removeAll { $0.route == route.id }
        states[route.id] = nil
    }

    /// Callers confirm first; a route is the user's own setup.
    public func delete(_ route: TransitRoute) {
        preferences.transitRoutes.removeAll { $0.id == route.id }
        journeys.removeAll { $0.route == route.id }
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
