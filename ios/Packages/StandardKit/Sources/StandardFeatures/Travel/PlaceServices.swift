import Foundation
import StandardIntegrations

/// Location and offline maps, created the first time the map opens (not at launch, so the
/// app never touches location services unless the map is used).
@MainActor
final class PlaceServices {
    private static var instance: PlaceServices?

    let location: LocationProvider
    let offline: OfflineMapStore

    private init(app: AppModel) {
        location = LocationProvider()
        offline = OfflineMapStore(preferences: app.preferences, directory: app.stateDirectory.appending(path: "OfflineMaps"))
    }

    static func shared(_ app: AppModel) -> PlaceServices {
        if let instance { return instance }
        let created = PlaceServices(app: app)
        instance = created
        return created
    }
}
