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

// MARK: Weather where the user is

extension Place {
    /// The id prefix of a place that follows the device ("weather where you are").
    public static let currentLocationPrefix = "here:"

    /// The device's position as a weather place, rounded to about a kilometre before it is
    /// stored or sent. The id changes with the rounded position, so a forecast is never shown
    /// for a place it was not made for.
    public static func currentLocation(latitude: Double, longitude: Double, name: String? = nil, detail: String? = nil) -> Place {
        let rounded = Place(id: "", name: "", latitude: latitude, longitude: longitude).coarse
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Place(id: currentLocationPrefix + String(format: "%.2f,%.2f", rounded.latitude, rounded.longitude),
                     name: trimmed.isEmpty ? "Current location" : trimmed, detail: detail,
                     latitude: rounded.latitude, longitude: rounded.longitude)
    }

    /// Whether this place came from the device's position rather than a search.
    public var isCurrentLocation: Bool { id.hasPrefix(Self.currentLocationPrefix) }
}

/// When the weather that follows the device takes a new position.
public enum WeatherLocationPolicy {
    /// At most one new fix in this time; opening the app more often keeps the last one.
    public static let relocateAfter: TimeInterval = 15 * 60
    /// Shorter moves keep the place and its forecast, so the rounding grid does not flip back
    /// and forth while the user stays in one town.
    public static let minimumMove: Double = 3_000

    /// Whether `fix` replaces the stored place.
    public static func shouldMove(from current: Place?, to fix: Place) -> Bool {
        guard let current, current.isCurrentLocation else { return true }
        return current.distance(to: fix) >= minimumMove
    }

    /// Whether it is time for a new fix.
    public static func isDue(lastFix: Date?, now: Date) -> Bool {
        guard let lastFix else { return true }
        return now < lastFix || now.timeIntervalSince(lastFix) >= relocateAfter
    }
}
