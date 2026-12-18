import CoreLocation
import Foundation
import StandardCore

/// The device's position for "weather where you are": one fix while the app is open, rounded
/// to about a kilometre on the device before anything else sees it, named after the town by
/// Apple's geocoder. Location services are touched only once the user turned this on.
@MainActor
public final class DeviceWeatherLocator: WeatherLocating {
    private var provider: LocationProvider?

    public init() {}

    private var location: LocationProvider {
        if let provider { return provider }
        let created = LocationProvider()
        provider = created
        return created
    }

    public var isAuthorized: Bool { location.isAuthorized }
    public var isDenied: Bool { location.isDenied }

    public func currentPlace() async -> Place? {
        guard let fix = await location.currentLocation() else { return nil }
        let rounded = Place.currentLocation(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude)
        let point = CLLocation(latitude: rounded.latitude, longitude: rounded.longitude)
        let geocoder = CLGeocoder()
        guard let mark = try? await geocoder.reverseGeocodeLocation(point).first else { return rounded }
        let town = mark.locality ?? mark.subAdministrativeArea ?? mark.administrativeArea
        return Place.currentLocation(latitude: rounded.latitude, longitude: rounded.longitude, name: town, detail: mark.country)
    }
}
