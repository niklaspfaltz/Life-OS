import Foundation
import Testing
@testable import StandardCore

@Suite struct TransitTests {
    let field = TransitStop(id: "8591", name: "Zürich, Sportplatz")
    let home = TransitStop(id: "8503", name: "Zürich, Bahnhof")

    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return c
    }

    func at(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: hour, minute: minute))!
    }

    func event(_ title: String, _ start: Date, _ end: Date) -> AgendaEvent {
        AgendaEvent(id: title, title: title, start: start, end: end, source: .apple)
    }

    @Test func afterEventStartsWhenTrainingEnds() throws {
        let route = TransitRoute(name: "Home after football", from: field, to: home, timing: .afterEvent, eventKeyword: "fussball", walkMinutes: 4)
        let events = [event("Fußball Training", at(18), at(19, 30)), event("Dinner", at(20), at(21))]
        let query = try #require(TransitPlanner.query(for: route, events: events, now: at(17)))
        #expect(query.time == at(19, 34))
        #expect(!query.isArrivalTime)
        #expect(query.event?.title == "Fußball Training")
        // Shortly after training it still shows the trip, from now.
        let late = try #require(TransitPlanner.query(for: route, events: events, now: at(19, 50)))
        #expect(late.time == at(19, 50))
        // Long after, nothing.
        #expect(TransitPlanner.query(for: route, events: events, now: at(20, 30)) == nil)
    }

    @Test func beforeEventArrivesInTime() throws {
        let route = TransitRoute(name: "To football", from: home, to: field, timing: .beforeEvent, eventKeyword: "Football", walkMinutes: 5)
        let events = [event("Football", at(18), at(19, 30))]
        let query = try #require(TransitPlanner.query(for: route, events: events, now: at(16)))
        #expect(query.time == at(17, 55))
        #expect(query.isArrivalTime)
        #expect(TransitPlanner.query(for: route, events: events, now: at(17, 58)) == nil)
    }

    @Test func travelEstimatesCountTheWalkOnceAndHonorDelayAndDirection() throws {
        func ride(_ depart: Date, _ arrive: Date, delayedUntil: Date? = nil) -> TransitConnection {
            TransitConnection(from: home, to: field, departure: TransitTime(planned: depart),
                              arrival: TransitTime(planned: arrive, expected: delayedUntil),
                              platform: nil, transfers: 0, legs: [])
        }
        var route = TransitRoute(name: "Trip", from: home, to: field, timing: .beforeEvent, eventKeyword: "Class", walkMinutes: 5)
        let events = [event("Class", at(10), at(11))]
        let before = try #require(TransitPlanner.query(for: route, events: events, now: at(8)))
        let there = [ride(at(9, 30), at(9, 55)), ride(at(9, 15), at(9, 45)), ride(at(9, 35), at(9, 54), delayedUntil: at(9, 57))]
        let outbound = TransitPlanner.plannedInterval(for: route, query: before, connections: there)
        #expect(outbound == DateInterval(start: at(9, 30), end: at(10)))
        #expect(TransitPlanner.plannedInterval(for: route, query: before, connections: [there[2]]) == nil)
        route.timing = .afterEvent
        let after = try #require(TransitPlanner.query(for: route, events: events, now: at(8)))
        let back = [ride(at(11, 4), at(11, 30)), ride(at(11, 20), at(11, 45)), ride(at(11, 8), at(11, 33))]
        let inbound = TransitPlanner.plannedInterval(for: route, query: after, connections: back)
        #expect(inbound == DateInterval(start: at(11, 3), end: at(11, 33)))
        route.timing = .now
        #expect(TransitPlanner.plannedInterval(for: route, query: after, connections: back) == nil)
    }

    @Test func nowRouteAndAllDayEntries() {
        let now = TransitRoute(name: "Any", from: home, to: field)
        #expect(TransitPlanner.query(for: now, events: [], now: at(9))?.time == at(9))
        let route = TransitRoute(name: "x", from: home, to: field, timing: .afterEvent, eventKeyword: "Camp")
        let allDay = AgendaEvent(id: "a", title: "Camp", start: at(0), end: at(23, 59), isAllDay: true, source: .apple)
        #expect(TransitPlanner.query(for: route, events: [allDay], now: at(9)) == nil)
    }

    @Test func connectionURL() throws {
        let query = TransitQuery(time: at(19, 34), isArrivalTime: false)
        let url = try #require(SwissTransport.connectionsURL(from: field, to: home, query: query))
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(url.host == "transport.opendata.ch")
        #expect(items["from"] == "8591")
        #expect(items["date"] == "2026-12-11")
        #expect(items["time"] == "19:34")
        #expect(items["isArrivalTime"] == "0")
        #expect(SwissTransport.stopSearchURL("Z") == nil)
    }

    @Test func parsesConnectionsWithDelayAndWalk() throws {
        let json = """
        {"connections":[{
          "from":{"station":{"id":"8591","name":"Zürich, Sportplatz","coordinate":{"type":"WGS84","x":47.39,"y":8.51}},
                  "departure":"2026-12-11T19:37:00+0100","departureTimestamp":1797014220,"delay":3,"platform":"",
                  "prognosis":{"platform":null,"departure":"2026-12-11T19:40:00+0100","arrival":null}},
          "to":{"station":{"id":"8503","name":"Zürich, Bahnhof"},"arrival":"2026-12-11T20:01:00+0100","arrivalTimestamp":1797015660,
                "delay":null,"platform":"7","prognosis":{"platform":"8","arrival":null,"departure":null}},
          "duration":"00d00:24:00","transfers":0,
          "sections":[
            {"journey":{"name":"B 31","category":"B","number":"31","operator":"VBZ","to":"Hegibachplatz"},"walk":null,
             "departure":{"station":{"id":"8591","name":"Zürich, Sportplatz"},"departure":"2026-12-11T19:37:00+0100","departureTimestamp":1797014220,"delay":3,"platform":"C","prognosis":{"platform":null,"departure":"2026-12-11T19:40:00+0100"}},
             "arrival":{"station":{"id":"8590","name":"Zürich, Löwenplatz"},"arrival":"2026-12-11T19:55:00+0100","arrivalTimestamp":1797015300,"prognosis":{}}},
            {"journey":null,"walk":{"duration":360},
             "departure":{"station":{"id":"8590","name":"Zürich, Löwenplatz"},"departureTimestamp":1797015300},
             "arrival":{"station":{"id":"8503","name":"Zürich, Bahnhof"},"arrivalTimestamp":1797015660}}
          ]},
          {"from":{"station":{"id":null,"name":null}},"to":{}}
        ]}
        """
        let connections = try SwissTransport.parseConnections(Data(json.utf8))
        #expect(connections.count == 1)
        let c = connections[0]
        #expect(c.departure.delayMinutes == 3)
        #expect(c.arrival.delayMinutes == nil)
        #expect(c.firstRide?.line == "B 31")
        #expect(c.firstRide?.direction == "Hegibachplatz")
        #expect(c.firstRide?.platform == "C")
        #expect(c.firstRide?.symbol == "bus.fill")
        #expect(c.legs.count == 2)
        #expect(c.legs[1].isWalk)
        #expect(c.duration == 24 * 60 - 3 * 60)
        #expect(c.from.latitude == 47.39)
    }

    @Test func parsesStopsAndRejectsGarbage() throws {
        let json = #"{"stations":[{"id":"8503000","name":"Zürich HB","coordinate":{"x":47.37,"y":8.54}},{"id":"8503000","name":"Zürich HB"},{"id":null,"name":"Somewhere"}]}"#
        let stops = try SwissTransport.parseStops(Data(json.utf8))
        #expect(stops.map(\.name) == ["Zürich HB"])
        #expect(throws: SwissTransport.ParseError.unreadable) { try SwissTransport.parseStops(Data("nope".utf8)) }
    }

    @Test func upcomingDropsDepartedConnections() {
        func connection(_ minute: Int, delay: Int? = nil) -> TransitConnection {
            let planned = at(19, minute)
            return TransitConnection(from: field, to: home,
                                     departure: TransitTime(planned: planned, expected: delay.map { planned.addingTimeInterval(Double($0 * 60)) }),
                                     arrival: TransitTime(planned: planned.addingTimeInterval(1200)), platform: nil, transfers: 0, legs: [])
        }
        let list = [connection(40), connection(30, delay: 5), connection(20), connection(50)]
        let shown = TransitPlanner.upcoming(list, now: at(19, 32), limit: 2)
        #expect(shown.map(\.departure.planned) == [at(19, 30), at(19, 40)])
    }

    @Test func routeDecodingIsTolerant() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"r","from":{"id":"1","name":"A"},"to":{"id":"2","name":"B"}}"#
        let route = try JSONDecoder().decode(TransitRoute.self, from: Data(json.utf8))
        #expect(route.timing == .now)
        #expect(route.walkMinutes == 5)
    }

    @Test func beforeEventFindsTheNextSpacedTitleAndSupportsPaging() throws {
        let start = at(18).addingTimeInterval(3 * 86400)
        let route = TransitRoute(name: "Gym", from: home, to: field, timing: .beforeEvent, eventKeyword: "Fussballtraining", walkMinutes: 6)
        let event = self.event("Fußball – Training", start, start.addingTimeInterval(3600))
        let query = try #require(TransitPlanner.query(for: route, events: [event], now: at(16)))
        #expect(query.time == start.addingTimeInterval(-360))
        let url = try #require(SwissTransport.connectionsURL(from: home, to: field, query: query, limit: 30, page: -1))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(URLQueryItem(name: "isArrivalTime", value: "1")))
        #expect(items.contains(URLQueryItem(name: "limit", value: "16")))
        #expect(items.contains(URLQueryItem(name: "page", value: "-1")))
    }

    @Test func useTimedBoardingStopInsteadOfAdjacentStreetStop() throws {
        let json = """
        {"connections":[{
          "from":{"station":{"id":"1","name":"Street"},"departureTimestamp":1000},
          "to":{"station":{"id":"3","name":"End"},"arrivalTimestamp":3000},
          "sections":[{"journey":{"category":"S","number":"1","passList":[
            {"station":{"id":"2","name":"Rail"},"departureTimestamp":1000,"platform":"4"},
            {"station":{"id":"3","name":"End"},"arrivalTimestamp":3000}]},
            "departure":{"station":{"id":"1","name":"Street"},"departureTimestamp":1000},
            "arrival":{"station":{"id":"3","name":"End"},"arrivalTimestamp":3000}}]
        }]}
        """
        let ride = try #require(try SwissTransport.parseConnections(Data(json.utf8)).first?.firstRide)
        #expect(ride.from.name == "Rail")
        #expect(ride.platform == "4")
    }
}
