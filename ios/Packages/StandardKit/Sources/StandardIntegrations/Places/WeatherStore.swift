import Foundation
import Observation
import StandardCore
import StandardData

/// Where the device is, for "weather where you are" (`DeviceWeatherLocator` on iPhone).
@MainActor
public protocol WeatherLocating: AnyObject {
    /// iOS lets Life OS use the location while it is open.
    var isAuthorized: Bool { get }
    /// The user said no (or it is restricted); only the Settings app can change that.
    var isDenied: Bool { get }
    /// One fix as a place rounded to about a kilometre, named after the town when that is
    /// known. Asks iOS for permission first if it never asked. nil when there is no fix.
    func currentPlace() async -> Place?
}

/// The forecast where the user is, or for the place they chose, from Open-Meteo. Off until
/// one of the two is chosen. The last forecast is kept in a file so Home and the standby
/// screen show it offline.
@MainActor
@Observable
public final class WeatherStore {
    public private(set) var report: WeatherReport?
    /// Called after a new forecast arrived (the day planner keeps outdoor ideas out of the rain).
    public var onReport: (() -> Void)?
    public private(set) var isLoading = false
    public private(set) var isLocating = false
    public private(set) var lastError: String?
    /// Following the device, but iOS does not allow the location.
    public private(set) var locationDenied = false

    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let fetcher: WebDataFetching
    @ObservationIgnored private let locator: WeatherLocating?
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var reportPlaceID: String?
    @ObservationIgnored private var lastFix: Date?

    public init(preferences: PreferencesStore, directory: URL, fetcher: WebDataFetching = URLSessionWebData(),
                locator: WeatherLocating? = nil) {
        self.preferences = preferences
        self.fetcher = fetcher
        self.locator = locator
        self.file = directory.appendingPathComponent("weather.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data),
           saved.placeID == preferences.weatherPlace?.id, saved.report.unit == preferences.temperatureUnit {
            report = saved.report
            reportPlaceID = saved.placeID
        }
    }

    public var place: Place? { preferences.weatherPlace }
    /// The weather follows the device rather than a chosen city.
    public var followsLocation: Bool { preferences.weatherFollowsLocation && locator != nil }
    /// This device can find its position (not in UI tests or previews).
    public var canFollowLocation: Bool { locator != nil }
    public var isEnabled: Bool { place != nil || followsLocation }

    /// Turns on the weather where the device is. iOS asks for the location the first time.
    public func followLocation() async {
        guard locator != nil else { return }
        preferences.weatherFollowsLocation = true
        lastFix = nil
        await refresh(force: true)
    }

    /// The weather for a city chosen by name, wherever the device is.
    public func choose(_ place: Place) {
        preferences.weatherFollowsLocation = false
        locationDenied = false
        preferences.weatherPlace = place
    }

    public func turnOff() {
        preferences.weatherFollowsLocation = false
        locationDenied = false
        preferences.weatherPlace = nil
    }

    /// Finds the device again when the weather follows it (at most every 15 minutes unless
    /// `force`), then fetches when the forecast is missing or older than 30 minutes (or always
    /// with `force`).
    public func refresh(force: Bool = false, now: Date = Date()) async {
        if followsLocation { await locate(force: force, now: now) }
        await fetch(force: force, now: now)
    }

    private func locate(force: Bool, now: Date) async {
        guard let locator, !isLocating else { return }
        locationDenied = locator.isDenied
        guard !locationDenied else { return }
        if !force, place?.isCurrentLocation == true, !WeatherLocationPolicy.isDue(lastFix: lastFix, now: now) { return }
        isLocating = true
        defer { isLocating = false }
        guard let fix = await locator.currentPlace() else {
            locationDenied = locator.isDenied
            return
        }
        lastFix = now
        // Turned off or switched to a city while the fix was on its way.
        guard preferences.weatherFollowsLocation else { return }
        if WeatherLocationPolicy.shouldMove(from: place, to: fix) {
            // The settings callback drops the old forecast; the fetch below gets the new one.
            preferences.weatherPlace = fix
        }
    }

    private func fetch(force: Bool, now: Date) async {
        guard let place else {
            report = nil
            lastError = nil
            return
        }
        let unit = preferences.temperatureUnit
        if !force, let report, reportPlaceID == place.id, report.unit == unit, report.isFresh(at: now) { return }
        guard !isLoading, let url = OpenMeteo.forecastURL(for: place, unit: unit) else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let data = try await fetcher.data(from: url)
            let fresh = try OpenMeteo.parseForecast(data, unit: unit, fetchedAt: now)
            guard preferences.weatherPlace?.id == place.id else { return }
            report = fresh
            reportPlaceID = place.id
            lastError = nil
            onReport?()
            if let encoded = try? JSONEncoder().encode(Saved(placeID: place.id, report: fresh)) {
                try? encoded.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? "The weather could not be loaded. Check the connection."
        }
    }

    /// Called when the place or unit changed: the old forecast no longer applies.
    public func settingsDidChange() {
        if reportPlaceID != preferences.weatherPlace?.id || report?.unit != preferences.temperatureUnit {
            report = nil
            reportPlaceID = nil
            try? FileManager.default.removeItem(at: file)
        }
        Task { await fetch(force: true, now: Date()) }
    }

    /// City search for Settings (Open-Meteo geocoding; only the typed name is sent).
    public func search(_ name: String) async throws -> [Place] {
        guard let url = OpenMeteo.searchURL(for: name, language: Locale.current.language.languageCode?.identifier ?? "en") else { return [] }
        return try OpenMeteo.parseSearch(try await fetcher.data(from: url))
    }

    private struct Saved: Codable {
        let placeID: String
        let report: WeatherReport
    }
}
