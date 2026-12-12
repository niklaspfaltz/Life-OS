import MapKit
import SwiftUI
import StandardCore
import StandardDesign

extension GeoPoint {
    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

extension MKPolyline {
    /// The points of the line.
    var geoPoints: [GeoPoint] {
        guard pointCount > 0 else { return [] }
        var coordinates = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: pointCount)
        getCoordinates(&coordinates, range: NSRange(location: 0, length: pointCount))
        return coordinates.map { GeoPoint($0) }
    }
}

extension MKRoute {
    /// The route as Apple Maps describes it, stretch by stretch.
    var stretches: [RouteStretch] {
        steps.map { RouteStretch(instruction: $0.instructions, notice: $0.notice, distance: $0.distance, path: $0.polyline.geoPoints) }
    }
}

extension MapTheme {
    /// The MapKit style the design starts from.
    var mapStyle: MapStyle {
        let elevation: MapStyle.Elevation = realisticElevation ? .realistic : .automatic
        switch base {
        case .standard: return .standard(elevation: elevation, pointsOfInterest: .all)
        case .muted: return .standard(elevation: elevation, emphasis: .muted)
        case .imagery: return .imagery(elevation: elevation)
        case .hybrid: return .hybrid(elevation: elevation)
        }
    }
}

/// Routes on foot and by car from Apple Maps, and the turn-by-turn steps made from them.
@MainActor
enum Directions {
    struct NoRoute: LocalizedError {
        var errorDescription: String? { "No route found." }
    }

    /// A route from `origin` (where the device is when nil) to `destination`.
    static func route(from origin: CLLocationCoordinate2D?, to destination: CLLocationCoordinate2D, driving: Bool) async throws -> MKRoute {
        let request = MKDirections.Request()
        request.source = origin.map { MKMapItem(placemark: MKPlacemark(coordinate: $0)) } ?? MKMapItem.forCurrentLocation()
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination))
        request.transportType = driving ? .automobile : .walking
        guard let route = try await MKDirections(request: request).calculate().routes.first else { throw NoRoute() }
        return route
    }

    /// Turn-by-turn steps for a whole route on foot or by car.
    static func steps(_ route: MKRoute, driving: Bool, destinationName: String) -> [NavStep] {
        StreetSteps.steps(route.stretches, kind: driving ? .drive : .walk, arrival: "Arrive at \(destinationName)", lastKind: .arrive,
                          travelTime: route.expectedTravelTime)
    }

    /// A trip by public transport with street directions for its walks to and from the stops,
    /// where Apple Maps has them; a walk without them stays a straight line to follow by eye.
    static func withStreetWalks(_ steps: [NavStep]) async -> [NavStep] {
        let walks = steps.indices.filter { steps[$0].kind == .walk && !steps[$0].followsStreets && steps[$0].distance > 80 }
        guard !walks.isEmpty else { return steps }
        let found = await withTaskGroup(of: (Int, [NavStep]?).self) { group in
            for index in walks {
                let walk = steps[index]
                let arrival = steps.indices.contains(index + 1) && steps[index + 1].kind == .arrive ? steps[index + 1] : nil
                group.addTask { @MainActor in
                    guard let start = walk.path.first,
                          let walkRoute = try? await Directions.route(from: start.coordinate, to: walk.end.coordinate, driving: false)
                    else { return (index, nil) }
                    let streetSteps = StreetSteps.steps(walkRoute.stretches, kind: .walk,
                                                        arrival: arrival?.instruction ?? "Arrive at \(walk.place ?? "the stop")",
                                                        lastKind: arrival == nil ? NavStep.Kind.walk : .arrive, travelTime: walkRoute.expectedTravelTime)
                    return (index, streetSteps.isEmpty ? nil : streetSteps)
                }
            }
            var found: [Int: [NavStep]] = [:]
            for await (index, streetSteps) in group { found[index] = streetSteps }
            return found
        }
        // From the last walk back, so the places of the earlier ones stay where they are.
        var progress = NavigationProgress(steps: steps)
        for index in walks.reversed() {
            if let streetSteps = found[index] { progress.replaceWalk(at: index, with: streetSteps) }
        }
        return progress.steps
    }

    /// The smallest map area showing all of `points`, with room around it (more below, for the panel).
    static func area(_ points: [GeoPoint]) -> MKMapRect? {
        guard let first = points.first else { return nil }
        var rect = MKMapRect(origin: MKMapPoint(first.coordinate), size: MKMapSize(width: 0, height: 0))
        for point in points.dropFirst() {
            rect = rect.union(MKMapRect(origin: MKMapPoint(point.coordinate), size: MKMapSize(width: 0, height: 0)))
        }
        let marginX = rect.size.width * 0.2 + 600
        let marginY = rect.size.height * 0.25 + 600
        return MKMapRect(x: rect.origin.x - marginX, y: rect.origin.y - marginY,
                         width: rect.size.width + 2 * marginX, height: rect.size.height + 2 * marginY + rect.size.height * 0.6)
    }

    /// The colour of a line on the map: buses, trams and boats keep their own, the rest the accent.
    static func lineColor(category: String?) -> Color {
        switch TransitLeg.symbol(category: category) {
        case "bus.fill": return StandardColor.category("#B0763A")
        case "tram.fill": return StandardColor.category("#66704F")
        case "ferry.fill": return StandardColor.category("#4A6382")
        default: return StandardColor.accent
        }
    }
}

/// A route's steps on the map: walks dotted, drives solid, rides in their line's colour with
/// a dot at every stop. Each line has a dark edge so it reads on any map design.
struct RouteOverlay: MapContent {
    let steps: [NavStep]

    var body: some MapContent {
        ForEach(steps) { step in
            if step.path.count >= 2 {
                let coordinates = step.path.map(\.coordinate)
                if step.kind == .ride {
                    let color = Directions.lineColor(category: step.category)
                    MapPolyline(coordinates: coordinates)
                        .stroke(Color.black.opacity(0.35), style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: coordinates)
                        .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                    ForEach(Array(coordinates.enumerated()), id: \.offset) { _, coordinate in
                        Annotation("", coordinate: coordinate) {
                            Circle()
                                .strokeBorder(color, lineWidth: 2.5)
                                .background(Circle().fill(Color.white))
                                .frame(width: 11, height: 11)
                                .accessibilityHidden(true)
                        }
                    }
                } else if step.kind == .drive {
                    MapPolyline(coordinates: coordinates)
                        .stroke(Color.black.opacity(0.35), style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: coordinates)
                        .stroke(StandardColor.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                } else {
                    MapPolyline(coordinates: coordinates)
                        .stroke(Color.black.opacity(0.3), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round, dash: [1, 10]))
                    MapPolyline(coordinates: coordinates)
                        .stroke(StandardColor.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round, dash: [1, 10]))
                }
            }
        }
    }
}
