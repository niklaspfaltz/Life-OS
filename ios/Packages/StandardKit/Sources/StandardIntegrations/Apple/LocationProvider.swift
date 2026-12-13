import CoreLocation
import Foundation
import Observation

/// Where the device is, while in use only, and only after the user taps a location button.
/// During directions it follows the device continuously until the directions end.
@MainActor
@Observable
public final class LocationProvider: NSObject, CLLocationManagerDelegate {
    public private(set) var authorization: CLAuthorizationStatus
    public private(set) var location: CLLocation?
    public private(set) var lastError: String?
    /// Whether directions are following the device.
    public private(set) var isFollowing = false

    @ObservationIgnored private let manager: CLLocationManager
    @ObservationIgnored private var waiting: [CheckedContinuation<CLLocation?, Never>] = []

    public override init() {
        let manager = CLLocationManager()
        self.manager = manager
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    public var isAuthorized: Bool { authorization == .authorizedWhenInUse || authorization == .authorizedAlways }
    public var isDenied: Bool { authorization == .denied || authorization == .restricted }

    /// Asks iOS for permission to use the location while the app is in use. iOS asks only once;
    /// after that the answer can be changed only in the Settings app.
    public func requestPermission() {
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
    }

    /// Asks for permission if needed, then for one location fix.
    public func currentLocation() async -> CLLocation? {
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        if isDenied { return nil }
        if isFollowing, let location, location.timestamp.timeIntervalSinceNow > -10 { return location }
        return await withCheckedContinuation { continuation in
            waiting.append(continuation)
            if isAuthorized { manager.requestLocation() }
        }
    }

    /// Follows the device for directions: the best accuracy, a fix every few metres, tuned to
    /// the way of travel. Only in the foreground; `stopFollowing()` returns to single fixes.
    public func startFollowing(activity: CLActivityType) {
        isFollowing = true
        manager.activityType = activity
        manager.desiredAccuracy = activity == .automotiveNavigation ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyBest
        manager.distanceFilter = activity == .automotiveNavigation ? 10 : 5
        manager.pausesLocationUpdatesAutomatically = false
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        if isAuthorized { manager.startUpdatingLocation() }
    }

    public func stopFollowing() {
        guard isFollowing else { return }
        isFollowing = false
        manager.stopUpdatingLocation()
        manager.activityType = .other
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = kCLDistanceFilterNone
    }

    private func finish(_ location: CLLocation?) {
        let continuations = waiting
        waiting = []
        continuations.forEach { $0.resume(returning: location) }
    }

    nonisolated public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            if self.isAuthorized, self.isFollowing { self.manager.startUpdatingLocation() }
            if self.isAuthorized, !self.waiting.isEmpty { self.manager.requestLocation() }
            if self.isDenied { self.finish(nil) }
        }
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let latest = locations.last
        Task { @MainActor in
            self.location = latest
            self.lastError = nil
            self.finish(latest)
        }
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            self.lastError = message
            self.finish(self.location)
        }
    }
}
