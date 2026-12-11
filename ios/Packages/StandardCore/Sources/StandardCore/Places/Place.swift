import Foundation

/// A named point on the map: the weather place, a saved destination, a stop.
public struct Place: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Region or country, shown under the name ("Zurich, Switzerland").
    public var detail: String?
    public var latitude: Double
    public var longitude: Double

    public init(id: String = UUID().uuidString, name: String, detail: String? = nil, latitude: Double, longitude: Double) {
        self.id = id
        self.name = name
        self.detail = detail
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isValid: Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude) && latitude.isFinite && longitude.isFinite
    }

    /// Coordinates rounded to about one kilometre before they leave the device: enough for a
    /// weather forecast, not enough to pinpoint a home.
    public var coarse: (latitude: Double, longitude: Double) {
        ((latitude * 100).rounded() / 100, (longitude * 100).rounded() / 100)
    }

    /// Great-circle distance in metres.
    public func distance(to other: Place) -> Double {
        let r = 6_371_000.0
        let φ1 = latitude * .pi / 180, φ2 = other.latitude * .pi / 180
        let dφ = (other.latitude - latitude) * .pi / 180, dλ = (other.longitude - longitude) * .pi / 180
        let a = sin(dφ / 2) * sin(dφ / 2) + cos(φ1) * cos(φ2) * sin(dλ / 2) * sin(dλ / 2)
        return 2 * r * atan2(a.squareRoot(), (1 - a).squareRoot())
    }
}
