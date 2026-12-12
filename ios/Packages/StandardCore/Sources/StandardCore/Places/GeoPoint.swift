import Foundation

/// A point on the earth (WGS 84), for distances on the map without MapKit.
public struct GeoPoint: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    static let earthRadius = 6_371_000.0

    /// Great-circle distance in metres.
    public func distance(to other: GeoPoint) -> Double {
        let φ1 = latitude * .pi / 180, φ2 = other.latitude * .pi / 180
        let dφ = (other.latitude - latitude) * .pi / 180, dλ = (other.longitude - longitude) * .pi / 180
        let a = sin(dφ / 2) * sin(dφ / 2) + cos(φ1) * cos(φ2) * sin(dλ / 2) * sin(dλ / 2)
        return 2 * Self.earthRadius * atan2(a.squareRoot(), (1 - a).squareRoot())
    }

    /// Metres east and north of `origin`; exact enough for the few kilometres around it.
    func offset(from origin: GeoPoint) -> (x: Double, y: Double) {
        let metresPerDegree = Self.earthRadius * .pi / 180
        return ((longitude - origin.longitude) * metresPerDegree * cos(origin.latitude * .pi / 180),
                (latitude - origin.latitude) * metresPerDegree)
    }

    /// The shortest distance in metres from this point to a line through `path` (to the point
    /// itself when the path has one point); nil for an empty path.
    public func distance(toPath path: [GeoPoint]) -> Double? {
        guard let first = path.first else { return nil }
        guard path.count > 1 else { return distance(to: first) }
        return nearestSegment(on: path)?.distance
    }

    /// The piece of `path` nearest to this point: the index of the point it starts at and the
    /// distance in metres. On a tie the later piece wins, so standing at a point of the path
    /// counts as having reached it. nil for a path of fewer than two points.
    public func nearestSegment(on path: [GeoPoint]) -> (index: Int, distance: Double)? {
        guard path.count > 1 else { return nil }
        var best: (index: Int, distance: Double)?
        for (index, (a, b)) in zip(path, path.dropFirst()).enumerated() {
            let (ax, ay) = a.offset(from: self), (bx, by) = b.offset(from: self)
            let dx = bx - ax, dy = by - ay
            let length = dx * dx + dy * dy
            // This point is the origin of the offsets.
            let t = length == 0 ? 0 : max(0, min(1, (-ax * dx - ay * dy) / length))
            let x = ax + t * dx, y = ay + t * dy
            let distance = (x * x + y * y).squareRoot()
            if best == nil || distance <= best!.distance + 0.01 { best = (index, distance) }
        }
        return best
    }

    /// The length of a line through `path` in metres.
    public static func length(_ path: [GeoPoint]) -> Double {
        zip(path, path.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }
}

public extension TransitStop {
    /// Where the stop is, when the operator says so.
    var point: GeoPoint? {
        guard let latitude, let longitude, latitude != 0 || longitude != 0,
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        return GeoPoint(latitude: latitude, longitude: longitude)
    }
}

public extension Place {
    var point: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }
}
