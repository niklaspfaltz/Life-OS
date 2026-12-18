import Foundation

/// One instruction while on the way: a turn on foot or by car, a ride, the arrival.
public struct NavStep: Hashable, Sendable, Identifiable {
    public enum Kind: String, Sendable {
        case walk, drive, ride, arrive
    }

    public var id: Int
    public var kind: Kind
    /// "Turn right onto Bahnhofstrasse", "S 12 towards Winterthur".
    public var instruction: String
    /// "Platform 3 · 3 stops", the street to follow; shown under the instruction.
    public var detail: String?
    /// Where the step ends: the turn, the stop to get off at, the destination.
    public var end: GeoPoint
    /// Metres along the way; 0 when not known.
    public var distance: Double
    /// The line the step follows, to notice leaving it (empty when not known).
    public var path: [GeoPoint]
    /// For a ride: when it departs, with the live forecast.
    public var departure: TransitTime?
    /// For a ride: the vehicle's category ("S", "B", "T").
    public var category: String?
    /// The stop or place the step leads to: where to get off for a ride, where a walk goes.
    public var place: String?
    /// For a ride: how many stops are ridden, when the operator lists them.
    public var rideStops: Int?
    /// Seconds the step is expected to take.
    public var duration: TimeInterval
    /// Whether `path` follows the streets (a route from Apple Maps) rather than a straight line,
    /// so that leaving it means leaving the way.
    public var followsStreets: Bool

    public init(id: Int, kind: Kind, instruction: String, detail: String? = nil, end: GeoPoint, distance: Double = 0,
                path: [GeoPoint] = [], departure: TransitTime? = nil, category: String? = nil, place: String? = nil,
                rideStops: Int? = nil, duration: TimeInterval = 0, followsStreets: Bool = false) {
        self.id = id
        self.kind = kind
        self.instruction = instruction
        self.detail = detail
        self.end = end
        self.distance = distance
        self.path = path
        self.departure = departure
        self.category = category
        self.place = place
        self.rideStops = rideStops
        self.duration = duration
        self.followsStreets = followsStreets
    }

    /// For a ride whose line runs through its stops: the stops still to come, the one to get off
    /// at included (1: get off at the next stop). nil for other steps.
    public func stopsLeft(from location: GeoPoint) -> Int? {
        guard kind == .ride, let rideStops, rideStops > 0, path.count == rideStops + 1,
              let nearest = location.nearestSegment(on: path) else { return nil }
        return path.count - 1 - nearest.index
    }

    /// The steps with `replacement` in place of `range`, numbered again from 0.
    public static func splice(_ steps: [NavStep], replacing range: Range<Int>, with replacement: [NavStep]) -> [NavStep] {
        var result = steps
        result.replaceSubrange(range.clamped(to: steps.indices), with: replacement)
        return renumbered(result)
    }

    public static func renumbered(_ steps: [NavStep]) -> [NavStep] {
        steps.enumerated().map { index, step in
            var step = step
            step.id = index
            return step
        }
    }

    /// How close counts as having reached the end of the step: stations are large and a
    /// moving car needs room, a turn on foot does not.
    public func arrivalRadius(accuracy: Double) -> Double {
        switch kind {
        case .walk: return 15 + min(max(accuracy, 0), 35)
        case .drive: return 40 + min(max(accuracy, 0), 40)
        case .ride: return 120 + min(max(accuracy, 0), 80)
        case .arrive: return 25 + min(max(accuracy, 0), 35)
        }
    }

    /// An SF Symbol for the instruction. Turn directions are read from the text in the
    /// languages Apple Maps writes most often here (English, German, French, Italian).
    public var symbol: String {
        switch kind {
        case .arrive: return "mappin.circle.fill"
        case .ride: return TransitLeg.symbol(category: category)
        case .walk, .drive: break
        }
        let text = instruction.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { text.contains($0) } }
        if has(["arrive", "destination", "ziel", "angekommen", "arrivée", "destinazione"]) { return "mappin.circle.fill" }
        if has(["roundabout", "kreisverkehr", "kreisel", "rond-point", "rotonda"]) { return "arrow.triangle.turn.up.right.circle" }
        if has(["u-turn", "wenden", "demi-tour", "inversione"]) { return "arrow.uturn.down" }
        let slight = has(["slight", "keep", "leicht", "halten", "légèrement", "serrez", "leggermente", "mantieni"])
        if has(["right", "rechts", "droite", "destra"]) { return slight ? "arrow.up.right" : "arrow.turn.up.right" }
        if has(["left", "links", "gauche", "sinistra"]) { return slight ? "arrow.up.left" : "arrow.turn.up.left" }
        return kind == .walk ? "figure.walk" : "arrow.up"
    }
}

/// Where the traveller is along a list of steps: the step under way moves on when its end is
/// reached (or a later step's end, after a jump in the location), and what is left is measured
/// from the location.
public struct NavigationProgress: Hashable, Sendable {
    public private(set) var steps: [NavStep]
    public private(set) var index = 0

    public init(steps: [NavStep]) {
        self.steps = steps
    }

    public var current: NavStep? { steps.indices.contains(index) ? steps[index] : nil }
    public var next: NavStep? { steps.indices.contains(index + 1) ? steps[index + 1] : nil }
    public var isFinished: Bool { index >= steps.count }

    /// Moves to the step after the furthest one whose end is within reach. Returns whether the
    /// step changed.
    @discardableResult
    public mutating func update(location: GeoPoint, accuracy: Double) -> Bool {
        guard !isFinished else { return false }
        guard let reached = steps[index...].lastIndex(where: { location.distance(to: $0.end) <= $0.arrivalRadius(accuracy: accuracy) })
        else { return false }
        index = reached + 1
        return true
    }

    /// Metres to the end of the step under way.
    public func distanceToStepEnd(from location: GeoPoint) -> Double {
        current.map { location.distance(to: $0.end) } ?? 0
    }

    /// Metres left: to the end of this step, then every later step.
    public func remainingDistance(from location: GeoPoint) -> Double {
        guard !isFinished else { return 0 }
        let later = steps[(index + 1)...].reduce(0) { $0 + max($1.distance, 0) }
        return distanceToStepEnd(from: location) + later
    }

    /// Seconds left: the rest of this step by the share of its distance still ahead, then
    /// every later step.
    public func remainingTime(from location: GeoPoint) -> TimeInterval {
        guard let current else { return 0 }
        let share = current.distance > 0 ? min(1, distanceToStepEnd(from: location) / current.distance) : 1
        return max(current.duration, 0) * share + steps[(index + 1)...].reduce(0) { $0 + max($1.duration, 0) }
    }

    /// How far the location is from the line of the step under way; nil unless the step goes
    /// on foot or by car along the streets (a vehicle keeps to its route, and a straight line
    /// to a stop is not the way to walk).
    public func offRouteDistance(from location: GeoPoint) -> Double? {
        guard let current, current.kind == .walk || current.kind == .drive, current.followsStreets else { return nil }
        return location.distance(toPath: current.path)
    }

    /// The stretch along the streets under way: this step and the ones after it of the same
    /// kind, and the arrival when the stretch ends the trip. Replaced as a whole when the
    /// traveller leaves the way; its last step says where a new route has to lead.
    public var streetStretch: Range<Int>? {
        guard let current, current.kind == .walk || current.kind == .drive, current.followsStreets else { return nil }
        var end = index
        while end < steps.count, steps[end].kind == current.kind, steps[end].followsStreets { end += 1 }
        if end < steps.count, steps[end].kind == .arrive { end += 1 }
        return index..<end
    }

    /// Puts a new route in place of the stretch under way (after leaving the way).
    public mutating func reroute(_ replacement: [NavStep]) {
        guard let range = streetStretch, !replacement.isEmpty else { return }
        steps = NavStep.splice(steps, replacing: range, with: replacement)
    }

    /// Puts street directions in place of the straight walk at `index` (and of the arrival right
    /// after it when `replacement` ends the trip itself). Only before that step is reached.
    public mutating func replaceWalk(at stepIndex: Int, with replacement: [NavStep]) {
        guard stepIndex >= index, steps.indices.contains(stepIndex), steps[stepIndex].kind == .walk, !replacement.isEmpty else { return }
        var end = stepIndex + 1
        if replacement.last?.kind == .arrive, end < steps.count, steps[end].kind == .arrive { end += 1 }
        steps = NavStep.splice(steps, replacing: stepIndex..<end, with: replacement)
    }

    /// Whether the traveller has left the way: far from the step's line with a fix good enough
    /// to be sure.
    public func isOffRoute(location: GeoPoint, accuracy: Double) -> Bool {
        guard accuracy >= 0, accuracy <= 50, let current, let distance = offRouteDistance(from: location) else { return false }
        let limit = (current.kind == .drive ? 80.0 : 45.0) + accuracy
        return distance > limit
    }
}

/// The steps for a trip by public transport: walk to the first stop, each ride (with the walks
/// between rides), walk to the destination, arrive.
public enum TransitSteps {
    /// `stopPoints` places stops the connection data gives no coordinates for.
    public static func steps(for trip: TransitItinerary, from origin: GeoPoint, to destination: GeoPoint, destinationName: String,
                             stopPoints: [String: GeoPoint] = [:]) -> [NavStep] {
        var steps: [NavStep] = []
        func add(_ kind: NavStep.Kind, _ instruction: String, detail: String? = nil, end: GeoPoint, distance: Double, path: [GeoPoint],
                 departure: TransitTime? = nil, category: String? = nil, place: String? = nil, rideStops: Int? = nil,
                 duration: TimeInterval = 0) {
            steps.append(NavStep(id: steps.count, kind: kind, instruction: instruction, detail: detail, end: end, distance: distance,
                                 path: path, departure: departure, category: category, place: place, rideStops: rideStops,
                                 duration: duration))
        }
        var here = origin
        for leg in trip.connection.legs {
            let start = stopPoints[leg.from.id] ?? leg.from.point ?? here
            guard let end = stopPoints[leg.to.id] ?? leg.to.point else { continue }
            if here.distance(to: start) > 30 {
                let time = TransitItineraryPlanner.walkSeconds(here, start)
                add(.walk, "Walk to \(leg.from.name)", detail: minutes(time), end: start, distance: here.distance(to: start),
                    path: [here, start], place: leg.from.name, duration: time)
            }
            if leg.isWalk {
                let time = leg.arrival.best.timeIntervalSince(leg.departure.best)
                add(.walk, "Walk to \(leg.to.name)", detail: minutes(time), end: end, distance: start.distance(to: end),
                    path: [start, end], place: leg.to.name, duration: time)
                here = end
                continue
            }
            let line = leg.line ?? "Ride"
            var parts: [String] = []
            if let platform = leg.platform, !platform.isEmpty { parts.append("Platform \(platform)") }
            if let count = leg.stopCount { parts.append(count == 1 ? "1 stop" : "\(count) stops") }
            let path = leg.stops.compactMap(\.point)
            let ridePath = path.count >= 2 && path.count == leg.stops.count ? path : [start, end]
            add(.ride, leg.direction.map { "\(line) towards \($0)" } ?? line, detail: parts.isEmpty ? nil : parts.joined(separator: " · "),
                end: end, distance: GeoPoint.length(ridePath), path: ridePath, departure: leg.departure, category: leg.category,
                place: leg.to.name, rideStops: leg.stopCount, duration: leg.arrival.best.timeIntervalSince(leg.departure.best))
            here = end
        }
        if here.distance(to: destination) > 30 {
            let time = TransitItineraryPlanner.walkSeconds(here, destination)
            add(.walk, "Walk to \(destinationName)", detail: minutes(time), end: destination, distance: here.distance(to: destination),
                path: [here, destination], place: destinationName, duration: time)
        }
        add(.arrive, "Arrive at \(destinationName)", end: destination, distance: 0, path: [], place: destinationName)
        return steps
    }

    static func minutes(_ seconds: TimeInterval) -> String {
        let value = max(1, Int((seconds / 60).rounded()))
        return value == 1 ? "1 min" : "\(value) min"
    }
}

/// One stretch of a route as Apple Maps describes it: what to do where it starts, and the line
/// it follows from there.
public struct RouteStretch: Hashable, Sendable {
    public var instruction: String
    public var notice: String?
    public var distance: Double
    public var path: [GeoPoint]

    public init(instruction: String, notice: String? = nil, distance: Double, path: [GeoPoint]) {
        self.instruction = instruction
        self.notice = notice
        self.distance = distance
        self.path = path
    }
}

/// Turn-by-turn steps on foot or by car from a route's stretches.
public enum StreetSteps {
    /// A stretch's instruction says what to do where it starts, so each step runs along one
    /// stretch and announces the next stretch's instruction where it ends; the last step ends
    /// the route with `arrival` (as `lastKind`, the step's own kind by default). A short last
    /// stretch ("The destination is on your right") joins the step before it, its words kept as
    /// the detail. The travel time is shared out by distance.
    public static func steps(_ stretches: [RouteStretch], kind: NavStep.Kind, arrival: String, lastKind: NavStep.Kind? = nil,
                             travelTime: TimeInterval) -> [NavStep] {
        var parts = stretches.filter { !$0.path.isEmpty }
        var arrivalNote: String?
        if parts.count >= 2, let last = parts.last, last.distance < 30 {
            parts.removeLast()
            var previous = parts.removeLast()
            previous.path += last.path
            previous.distance = max(previous.distance, 0) + max(last.distance, 0)
            arrivalNote = words(last.instruction)
            parts.append(previous)
        }
        let total = parts.reduce(0) { $0 + max($1.distance, 0) }
        return parts.enumerated().compactMap { index, stretch in
            guard let end = stretch.path.last else { return nil }
            let isLast = index == parts.count - 1
            let following = isLast ? nil : parts[index + 1]
            return NavStep(id: index, kind: isLast ? (lastKind ?? kind) : kind,
                           instruction: isLast ? arrival : (following.flatMap { words($0.instruction) } ?? "Continue"),
                           detail: isLast ? arrivalNote : following?.notice, end: end, distance: max(stretch.distance, 0), path: stretch.path,
                           duration: total > 0 ? travelTime * max(stretch.distance, 0) / total : 0, followsStreets: true)
        }
    }

    private static func words(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
