import Foundation
import Observation
import StandardCore
import StandardData

/// The forecast for the place chosen in Settings, from Open-Meteo. Off until a place is
/// chosen. The last forecast is kept in a file so the standby screen shows it offline.
@MainActor
@Observable
public final class WeatherStore {
    public private(set) var report: WeatherReport?
    public private(set) var isLoading = false
    public private(set) var lastError: String?

    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let fetcher: WebDataFetching
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var reportPlaceID: String?

    public init(preferences: PreferencesStore, directory: URL, fetcher: WebDataFetching = URLSessionWebData()) {
        self.preferences = preferences
        self.fetcher = fetcher
        self.file = directory.appendingPathComponent("weather.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data),
           saved.placeID == preferences.weatherPlace?.id, saved.report.unit == preferences.temperatureUnit {
            report = saved.report
            reportPlaceID = saved.placeID
        }
    }

    public var place: Place? { preferences.weatherPlace }
    public var isEnabled: Bool { place != nil }

    /// Fetches when the forecast is missing or older than 30 minutes (or always with `force`).
    public func refresh(force: Bool = false, now: Date = Date()) async {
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
        Task { await refresh(force: true) }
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
