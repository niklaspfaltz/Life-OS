import Foundation
import Testing
@testable import StandardCore

/// Door-to-door trips by public transport and following a route step by step.
@Suite struct NavigationTests {
    // Around Zurich: a home, two stops near it, a stop near the destination, the destination.
    let home = GeoPoint(latitude: 47.3700, longitude: 8.5400)
    let destination = GeoPoint(latitude: 47.3900, longitude: 8.5150)
    let nearStop = TransitStop(id: "A", name: "Stop A", latitude: 47.3705, longitude: 8.5405)
    let otherStop = TransitStop(id: "B", name: "Stop B", latitude: 47.3720, longitude: 8.5420)
    let farStop = TransitStop(id: "F", name: "Far", latitude: 47.4200, longitude: 8.6000)
    let endStop = TransitStop(id: "E", name: "Stop E", latitude: 47.3897, longitude: 8.5152)
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func connection(from: TransitStop, departIn minutes: Double, arriveIn arrival: Double, line: String = "S 12",
                    delay: Double = 0) -> TransitConnection {
        let departure = TransitTime(planned: now.addingTimeInterval(minutes * 60),
                                    expected: delay == 0 ? nil : now.addingTimeInterval((minutes + delay) * 60))
        let leg = TransitLeg(line: line, category: "S", direction: "Winterthur", from: from, to: endStop, departure: departure,
                             arrival: TransitTime(planned: now.addingTimeInterval(arrival * 60)), platform: "3",
                             stops: [from, TransitStop(id: "M", name: "Middle", latitude: 47.38, longitude: 8.53), endStop])
        return TransitConnection(from: from, to: endStop, departure: departure,
                                 arrival: TransitTime(planned: now.addingTimeInterval(arrival * 60)), platform: "3", transfers: 0, legs: [leg])
    }

    @Test func distancesOnTheMap() throws {
        let zurich = GeoPoint(latitude: 47.3769, longitude: 8.5417)
        let bern = GeoPoint(latitude: 46.9480, longitude: 7.4474)
        #expect(abs(zurich.distance(to: bern) - 95_500) < 1_500)
        // 100 m east of a north-south line is 100 m from it; past its end it is the distance to the end.
        let line = [GeoPoint(latitude: 47.0, longitude: 8.0), GeoPoint(latitude: 47.01, longitude: 8.0)]
        let east = GeoPoint(latitude: 47.005, longitude: 8.0 + 100 / (111_195 * cos(47.005 * .pi / 180)))
        #expect(abs(try #require(east.distance(toPath: line)) - 100) < 1)
        let beyond = GeoPoint(latitude: 47.02, longitude: 8.0)
        #expect(abs(try #require(beyond.distance(toPath: line)) - beyond.distance(to: line[1])) < 1)
        #expect(beyond.distance(toPath: []) == nil)
        #expect(abs(GeoPoint.length(line) - 1_112) < 2)
    }

    @Test func stopsWithinWalkingDistanceNearestFirst() {
        let found = TransitItineraryPlanner.candidates([farStop, otherStop, nearStop, TransitStop(id: "X", name: "No place")], near: home)
        #expect(found.map(\.id) == ["A", "B"])
        #expect(TransitItineraryPlanner.walkSeconds(home, home) == 0)
        // About 67 m in a straight line: 87 m on the streets, 70 s, so 2 minutes.
        #expect(TransitItineraryPlanner.walkSeconds(home, nearStop.point!) == 120)
    }

    @Test func tripsWorthTakingInTheOrderToSetOff() {
        let trips = TransitItineraryPlanner.itineraries([
            connection(from: nearStop, departIn: 0, arriveIn: 20),                   // gone: the walk takes 2 min
            connection(from: nearStop, departIn: 8, arriveIn: 25),                   // leave in 6, arrive 25 + walk
            connection(from: otherStop, departIn: 9, arriveIn: 30, line: "S 5"),     // beaten: leaves earlier than the next, arrives later
            connection(from: nearStop, departIn: 12, arriveIn: 28, line: "S 7"),
            connection(from: nearStop, departIn: 12, arriveIn: 28, line: "S 7"),     // the same connection twice
            connection(from: nearStop, departIn: 20, arriveIn: 40, delay: 3),
        ], from: home, to: destination, now: now)
        #expect(trips.map(\.connection.legs[0].line) == ["S 12", "S 7", "S 12"])
        #expect(trips[0].leaveAt == now.addingTimeInterval(6 * 60))
        #expect(trips[2].leaveAt == now.addingTimeInterval(21 * 60))   // departs at 23 with the delay
        #expect(trips.allSatisfy { $0.walkFromStop == 60 })
        #expect(trips[1].duration == 28 * 60 + 60 - 10 * 60)
    }

    @Test func stopsWithoutCoordinatesArePlacedFromTheSearch() {
        let bare = TransitStop(id: "A", name: "Stop A")
        let trips = TransitItineraryPlanner.itineraries([connection(from: bare, departIn: 10, arriveIn: 30)], from: home, to: destination,
                                                       stopPoints: ["A": nearStop.point!], now: now)
        #expect(trips.count == 1)
        #expect(TransitItineraryPlanner.itineraries([connection(from: bare, departIn: 10, arriveIn: 30)], from: home, to: destination, now: now).isEmpty)
    }

    @Test func aProviderWalkToAStationDoesNotChangeTheDoorToPlatformTime() throws {
        let direct = connection(from: nearStop, departIn: 12, arriveIn: 30)
        var via = direct
        via.from = otherStop
        via.departure = TransitTime(planned: now.addingTimeInterval(6 * 60))
        via.legs.insert(TransitLeg(line: nil, category: nil, direction: nil, from: otherStop, to: nearStop,
                                   departure: via.departure, arrival: direct.departure, platform: nil, isWalk: true), at: 0)
        let trips = TransitItineraryPlanner.itineraries([via, direct], from: home, to: destination, now: now)
        #expect(trips.count == 1)
        let trip = try #require(trips.first)
        #expect(trip.connection.from == nearStop)
        #expect(trip.walkToStop == 120)
        let steps = TransitSteps.steps(for: trip, from: home, to: destination, destinationName: "End")
        #expect(steps.first?.duration == trip.walkToStop)
        #expect(steps.first?.place == nearStop.name)
    }

    @Test func stepsForATripByPublicTransport() throws {
        let trip = TransitItinerary(connection: connection(from: nearStop, departIn: 8, arriveIn: 25), walkToStop: 120, walkFromStop: 60)
        let steps = TransitSteps.steps(for: trip, from: home, to: destination, destinationName: "Office")
        #expect(steps.map(\.kind) == [.walk, .ride, .walk, .arrive])
        #expect(steps[0].instruction == "Walk to Stop A")
        #expect(steps[1].instruction == "S 12 towards Winterthur")
        #expect(steps[1].detail == "Platform 3 · 2 stops")
        #expect(steps[1].place == "Stop E")
        #expect(steps[0].place == "Stop A")
        #expect(steps[1].path.count == 3)
        #expect(steps[1].symbol == "train.side.front.car")
        #expect(steps[2].instruction == "Walk to Office")
        #expect(steps.map(\.id) == [0, 1, 2, 3])
        #expect(steps[0].duration == 120)
        #expect(steps[1].duration == 17 * 60)
        #expect(steps[1].rideStops == 2)
        #expect(!steps[0].followsStreets)
    }

    @Test func progressMovesOnAndMeasuresWhatIsLeft() {
        let a = GeoPoint(latitude: 47.0, longitude: 8.0)
        let b = GeoPoint(latitude: 47.001, longitude: 8.0)          // ~111 m north
        let c = GeoPoint(latitude: 47.001, longitude: 8.002)        // ~152 m east of b
        let steps = [
            NavStep(id: 0, kind: .walk, instruction: "Head north", end: b, distance: 111, path: [a, b]),
            NavStep(id: 1, kind: .walk, instruction: "Turn right onto Main Street", end: c, distance: 152, path: [b, c]),
            NavStep(id: 2, kind: .arrive, instruction: "Arrive", end: c),
        ]
        var progress = NavigationProgress(steps: steps)
        let atStart = progress.update(location: a, accuracy: 5)
        #expect(!atStart)
        #expect(abs(progress.remainingDistance(from: a) - 263) < 3)
        let atCorner = progress.update(location: GeoPoint(latitude: 47.00095, longitude: 8.0), accuracy: 5)
        #expect(atCorner)
        #expect(progress.current?.id == 1)
        #expect(progress.next?.id == 2)
        // Reaching the destination finishes both remaining steps at once.
        let atDestination = progress.update(location: c, accuracy: 5)
        #expect(atDestination)
        #expect(progress.isFinished)
        #expect(progress.remainingDistance(from: c) == 0)
        #expect(progress.current == nil)
    }

    @Test func leavingTheWayIsNoticedOnlyWithAGoodFix() {
        let a = GeoPoint(latitude: 47.0, longitude: 8.0)
        let b = GeoPoint(latitude: 47.002, longitude: 8.0)
        let progress = NavigationProgress(steps: [NavStep(id: 0, kind: .walk, instruction: "Head north", end: b, distance: 222, path: [a, b],
                                                          followsStreets: true)])
        let onTheWay = GeoPoint(latitude: 47.001, longitude: 8.0002)        // ~15 m off
        let away = GeoPoint(latitude: 47.001, longitude: 8.0015)            // ~114 m off
        #expect(!progress.isOffRoute(location: onTheWay, accuracy: 10))
        #expect(progress.isOffRoute(location: away, accuracy: 10))
        #expect(!progress.isOffRoute(location: away, accuracy: 120))
        let riding = NavigationProgress(steps: [NavStep(id: 0, kind: .ride, instruction: "S 12", end: b, path: [a, b])])
        #expect(!riding.isOffRoute(location: away, accuracy: 5))
        // A straight line to a stop is not the way to walk.
        let straight = NavigationProgress(steps: [NavStep(id: 0, kind: .walk, instruction: "Walk to Stop A", end: b, path: [a, b])])
        #expect(!straight.isOffRoute(location: away, accuracy: 10))
    }

    @Test func turnSymbolsFromTheInstruction() {
        func symbol(_ text: String, _ kind: NavStep.Kind = .drive) -> String {
            NavStep(id: 0, kind: kind, instruction: text, end: GeoPoint(latitude: 0, longitude: 0)).symbol
        }
        #expect(symbol("Turn right onto Bahnhofstrasse") == "arrow.turn.up.right")
        #expect(symbol("Links abbiegen auf Seestrasse") == "arrow.turn.up.left")
        #expect(symbol("Leicht rechts halten") == "arrow.up.right")
        #expect(symbol("Im Kreisverkehr die zweite Ausfahrt nehmen") == "arrow.triangle.turn.up.right.circle")
        #expect(symbol("Das Ziel befindet sich rechts") == "mappin.circle.fill")
        #expect(symbol("Continue on Main Street") == "arrow.up")
        #expect(symbol("Continue", .walk) == "figure.walk")
        #expect(NavStep(id: 0, kind: .ride, instruction: "B 31", end: GeoPoint(latitude: 0, longitude: 0), category: "B").symbol == "bus.fill")
    }

    @Test func passListGivesStopsAndTheirCount() throws {
        let json = """
        {"connections":[{
          "from":{"station":{"id":"1","name":"A","coordinate":{"x":47.37,"y":8.54}},"departureTimestamp":1797014220},
          "to":{"station":{"id":"3","name":"C","coordinate":{"x":47.39,"y":8.51}},"arrivalTimestamp":1797015660},
          "transfers":0,
          "sections":[{"journey":{"category":"T","number":"4","to":"Tiefenbrunnen","passList":[
              {"station":{"id":"1","name":"A","coordinate":{"x":47.37,"y":8.54}},"departureTimestamp":1797014220},
              {"station":{"id":"2","name":"B","coordinate":{"x":47.38,"y":8.53}},"arrivalTimestamp":1797014800},
              {"station":{"id":"3","name":"C","coordinate":{"x":47.39,"y":8.51}},"arrivalTimestamp":1797015660}]},
            "departure":{"station":{"id":"1","name":"A"},"departureTimestamp":1797014220,"platform":"D"},
            "arrival":{"station":{"id":"3","name":"C"},"arrivalTimestamp":1797015660}}]
        }]}
        """
        let leg = try #require(try SwissTransport.parseConnections(Data(json.utf8)).first?.legs.first)
        #expect(leg.line == "T 4")
        #expect(leg.stops.map(\.id) == ["1", "2", "3"])
        #expect(leg.stopCount == 2)
        #expect(leg.symbol == "tram.fill")
        // Legs saved before the list existed still decode.
        let old = #"{"line":"B 1","from":{"id":"1","name":"A"},"to":{"id":"2","name":"B"},"departure":{"planned":0},"arrival":{"planned":60},"isWalk":false}"#
        let decoded = try JSONDecoder().decode(TransitLeg.self, from: Data(old.utf8))
        #expect(decoded.stops.isEmpty)
        #expect(decoded.stopCount == nil)
    }

    @Test func theNearestPieceOfALine() throws {
        let line = [GeoPoint(latitude: 47.0, longitude: 8.0), GeoPoint(latitude: 47.001, longitude: 8.0), GeoPoint(latitude: 47.002, longitude: 8.0)]
        #expect(try #require(GeoPoint(latitude: 47.0004, longitude: 8.0).nearestSegment(on: line)).index == 0)
        // At a point of the line, it counts as reached.
        #expect(try #require(line[1].nearestSegment(on: line)).index == 1)
        #expect(line[1].nearestSegment(on: [line[0]]) == nil)
    }

    @Test func stopsStillToComeOnARide() {
        let stops = (0..<4).map { GeoPoint(latitude: 47.0 + Double($0) * 0.005, longitude: 8.0) }
        let ride = NavStep(id: 0, kind: .ride, instruction: "T 4", end: stops[3], path: stops, rideStops: 3)
        #expect(ride.stopsLeft(from: stops[0]) == 3)
        #expect(ride.stopsLeft(from: GeoPoint(latitude: 47.0075, longitude: 8.0)) == 2)
        #expect(ride.stopsLeft(from: stops[2]) == 1)
        // Without a line through every stop the count is not known.
        #expect(NavStep(id: 0, kind: .ride, instruction: "T 4", end: stops[3], path: [stops[0], stops[3]], rideStops: 3).stopsLeft(from: stops[1]) == nil)
        #expect(NavStep(id: 0, kind: .walk, instruction: "Walk", end: stops[3], path: stops, rideStops: 3).stopsLeft(from: stops[1]) == nil)
    }

    @Test func streetDirectionsAnnounceEachTurnWhereItIs() {
        let a = GeoPoint(latitude: 47.0, longitude: 8.0), b = GeoPoint(latitude: 47.001, longitude: 8.0)
        let c = GeoPoint(latitude: 47.001, longitude: 8.001), d = GeoPoint(latitude: 47.00103, longitude: 8.001)
        let stretches = [
            RouteStretch(instruction: "", distance: 0, path: [a]),
            RouteStretch(instruction: "Turn right onto Main Street", distance: 100, path: [a, b]),
            RouteStretch(instruction: "Turn left onto Lake Road", notice: "Stairs", distance: 50, path: [b, c]),
            RouteStretch(instruction: "The destination is on your right", distance: 5, path: [c, d]),
        ]
        let steps = StreetSteps.steps(stretches, kind: .walk, arrival: "Arrive at Office", lastKind: .arrive, travelTime: 155)
        #expect(steps.map(\.instruction) == ["Turn right onto Main Street", "Turn left onto Lake Road", "Arrive at Office"])
        #expect(steps.map(\.kind) == [.walk, .walk, .arrive])
        #expect(steps[0].end == a)
        #expect(steps[1].end == b)
        #expect(steps[1].detail == "Stairs")
        #expect(steps[1].duration == 100)
        #expect(steps[2].end == d)
        #expect(steps[2].distance == 55)
        #expect(steps[2].detail == "The destination is on your right")
        #expect(steps.allSatisfy { $0.followsStreets })
        #expect(StreetSteps.steps([], kind: .drive, arrival: "Arrive", travelTime: 60).isEmpty)
    }

    @Test func leavingTheWayReplacesTheStretchUnderWay() {
        let a = GeoPoint(latitude: 47.0, longitude: 8.0), b = GeoPoint(latitude: 47.001, longitude: 8.0)
        func step(_ kind: NavStep.Kind, _ text: String, streets: Bool = false) -> NavStep {
            NavStep(id: 0, kind: kind, instruction: text, end: b, path: [a, b], followsStreets: streets)
        }
        var progress = NavigationProgress(steps: NavStep.renumbered([
            step(.walk, "Turn right", streets: true), step(.walk, "Arrive at Stop A", streets: true), step(.ride, "S 12"),
            step(.walk, "Walk to Office"), step(.arrive, "Arrive at Office"),
        ]))
        #expect(progress.streetStretch == 0..<2)
        progress.reroute([step(.walk, "Turn left", streets: true), step(.walk, "Go straight", streets: true), step(.walk, "Arrive at Stop A", streets: true)])
        #expect(progress.steps.map(\.instruction) == ["Turn left", "Go straight", "Arrive at Stop A", "S 12", "Walk to Office", "Arrive at Office"])
        #expect(progress.steps.map(\.id) == Array(0..<6))
        // Street directions for the last walk take the arrival's place too.
        progress.replaceWalk(at: 4, with: [step(.walk, "Turn right", streets: true), step(.arrive, "Arrive at Office", streets: true)])
        #expect(progress.steps.map(\.instruction).suffix(3) == ["S 12", "Turn right", "Arrive at Office"])
        #expect(progress.steps.count == 6)
        // A ride has no street stretch to replace.
        let riding = NavigationProgress(steps: [step(.ride, "S 12"), step(.arrive, "Arrive")])
        #expect(riding.streetStretch == nil)
    }

    @Test func timeLeftShrinksAlongTheStep() {
        let a = GeoPoint(latitude: 47.0, longitude: 8.0), b = GeoPoint(latitude: 47.0009, longitude: 8.0)
        let progress = NavigationProgress(steps: [
            NavStep(id: 0, kind: .walk, instruction: "Head north", end: b, distance: 100, path: [a, b], duration: 80),
            NavStep(id: 1, kind: .arrive, instruction: "Arrive", end: b, duration: 0),
        ])
        #expect(abs(progress.remainingTime(from: a) - 80) < 0.5)
        #expect(abs(progress.remainingTime(from: GeoPoint(latitude: 47.00045, longitude: 8.0)) - 40) < 1.5)
    }

    @Test func questionsForATripPairTheNearestStops() throws {
        let secondEnd = TransitStop(id: "E2", name: "Stop E2", latitude: 47.3910, longitude: 8.5160)
        let requests = try TransitItineraryPlanner.requests(from: home, to: destination, startStops: [farStop, otherStop, nearStop],
                                                            endStops: [secondEnd, endStop], now: now)
        #expect(requests.map { "\($0.from.id)-\($0.to.id)" } == ["A-E", "A-E2", "B-E", "B-E2"])
        #expect(requests[0].query.time == now.addingTimeInterval(120))
        #expect(requests[2].query.time == now.addingTimeInterval(300))
        #expect(requests.allSatisfy { !$0.query.isArrivalTime })
        #expect(throws: TransitPlanProblem.shortWalk) {
            try TransitItineraryPlanner.requests(from: home, to: nearStop.point!, startStops: [nearStop], endStops: [nearStop], now: now)
        }
        #expect(throws: TransitPlanProblem.noStopsNearStart) {
            try TransitItineraryPlanner.requests(from: home, to: destination, startStops: [farStop], endStops: [endStop], now: now)
        }
        #expect(throws: TransitPlanProblem.noStopsNearDestination) {
            try TransitItineraryPlanner.requests(from: home, to: destination, startStops: [nearStop], endStops: [], now: now)
        }
        #expect(TransitItineraryPlanner.stopPoints([nearStop, TransitStop(id: "X", name: "No place"), nearStop]) == ["A": nearStop.point!])
        #expect(TransitPlanProblem.noConnections.errorDescription == "No connections found for the next hours.")
    }
}
