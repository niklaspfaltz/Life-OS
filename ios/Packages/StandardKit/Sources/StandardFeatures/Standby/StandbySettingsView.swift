import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Settings → Standby: which pages, night dimming, world clock cities, weather place.
struct StandbySettingsView: View {
    @Environment(AppModel.self) private var app
    /// False inside standby itself, which is already running.
    var showsStart = true
    @State private var addingZone = false
    @State private var starting = false

    var body: some View {
        @Bindable var preferences = app.preferences
        Form {
            if showsStart {
            Section {
                Button { starting = true } label: {
                    Label("Start standby", systemImage: "play.rectangle")
                }
                .accessibilityIdentifier("standby.start")
            } footer: {
                Text("Leave your iPhone or iPad on a stand. The screen stays on while standby is open. Swipe between pages, tap for controls. On iPhone, turn it sideways for the wide layout.")
                    .sectionText()
            }
            }

            Section {
                ForEach(orderedPages) { page in
                    Toggle(isOn: Binding(get: { preferences.standby.isEnabled(page) },
                                         set: { preferences.standby.setEnabled(page, $0) })) {
                        Label(page.title, systemImage: page.symbol)
                    }
                    .disabled(preferences.standby.pages == [page])
                }
                .onMove { from, to in
                    var all = orderedPages
                    all.move(fromOffsets: from, toOffset: to)
                    preferences.standby.pages = all.filter { preferences.standby.isEnabled($0) }
                }
            } header: { Text("Pages").sectionText() } footer: {
                Text("Hold and drag to change the order.").sectionText()
            }

            Section {
                Toggle("Show seconds", isOn: $preferences.standby.showsSeconds)
                Toggle("Dim at night", isOn: $preferences.standby.nightDim)
                if preferences.standby.nightDim {
                    Picker("From", selection: $preferences.standby.nightStartHour) {
                        ForEach(0..<24, id: \.self) { Text(hourText($0)).tag($0) }
                    }
                    Picker("Until", selection: $preferences.standby.nightEndHour) {
                        ForEach(0..<24, id: \.self) { Text(hourText($0)).tag($0) }
                    }
                }
            } header: { Text("Display").sectionText() } footer: {
                Text("At night the screen turns dim red so it does not light up the room.").sectionText()
            }

            Section {
                NavigationLink {
                    WeatherPlaceView()
                } label: {
                    LabeledContent("Weather place", value: app.weather.place?.name ?? "Off")
                }
                Picker("Units", selection: $preferences.temperatureUnit) {
                    Text("Celsius").tag(TemperatureUnit.celsius)
                    Text("Fahrenheit").tag(TemperatureUnit.fahrenheit)
                }
            } header: { Text("Weather").sectionText() } footer: {
                Text("Forecasts come from Open-Meteo, a free weather service. Only the place's coordinates, rounded to about a kilometre, are sent; nothing about you.")
                    .sectionText()
            }

            Section {
                ForEach(preferences.standby.worldClockZones, id: \.self) { zone in
                    LabeledContent(cityName(zone), value: ClockText.time(Date(), timeZone: TimeZone(identifier: zone) ?? .current))
                }
                .onDelete { preferences.standby.worldClockZones.remove(atOffsets: $0) }
                .onMove { preferences.standby.worldClockZones.move(fromOffsets: $0, toOffset: $1) }
                Button("Add city", systemImage: "plus") { addingZone = true }
            } header: { Text("World clock").sectionText() }
        }
        .navigationTitle("Standby")
        .toolbar { EditButton() }
        .sheet(isPresented: $addingZone) {
            TimeZonePicker { zone in
                if !preferences.standby.worldClockZones.contains(zone) { preferences.standby.worldClockZones.append(zone) }
            }
        }
        .fullScreenCover(isPresented: $starting) { StandbyView(start: preferences.standby.pages.first) }
    }

    /// Enabled pages in their order, then the switched-off ones.
    private var orderedPages: [StandbyPage] {
        let enabled = app.preferences.standby.pages
        return enabled + StandbyPage.allCases.filter { !enabled.contains($0) }
    }

    private func hourText(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func cityName(_ zone: String) -> String {
        (zone.split(separator: "/").last.map(String.init) ?? zone).replacingOccurrences(of: "_", with: " ")
    }
}

/// Searchable list of time zones for the world clock.
struct TimeZonePicker: View {
    @Environment(\.dismiss) private var dismiss
    var onPick: (String) -> Void
    @State private var query = ""

    var body: some View {
        let all = TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") && !$0.hasPrefix("Etc/") }
        let shown = query.isEmpty ? all : all.filter { $0.replacingOccurrences(of: "_", with: " ").localizedCaseInsensitiveContains(query) }
        NavigationStack {
            List(shown, id: \.self) { zone in
                Button {
                    onPick(zone)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text((zone.split(separator: "/").last.map(String.init) ?? zone).replacingOccurrences(of: "_", with: " "))
                            .foregroundStyle(StandardColor.textPrimary)
                        Text(zone.replacingOccurrences(of: "_", with: " ")).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                    }
                }
            }
            .searchable(text: $query, prompt: "City or region")
            .navigationTitle("Add city")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// Choose the weather place by name. No location permission is needed.
struct WeatherPlaceView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var searching = false
    @State private var error: String?

    var body: some View {
        List {
            if let place = app.weather.place {
                Section {
                    LabeledContent(place.name, value: place.detail ?? "")
                    if let report = app.weather.report {
                        LabeledContent("Now", value: "\(WeatherStandbyPage.degrees(report.temperature)) · \(report.condition.title)")
                    } else if let message = app.weather.lastError {
                        Text(message).font(StandardFont.caption).foregroundStyle(StandardColor.warning)
                    }
                    Button("Turn weather off", role: .destructive) { app.preferences.weatherPlace = nil }
                } header: { Text("Current place").sectionText() }
            }
            Section {
                if searching { ProgressView() }
                ForEach(results) { place in
                    Button {
                        app.preferences.weatherPlace = place
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name).foregroundStyle(StandardColor.textPrimary)
                            if let detail = place.detail { Text(detail).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary) }
                        }
                    }
                }
                if !searching, results.isEmpty, query.count >= 2 {
                    Text("No places found.").foregroundStyle(StandardColor.textSecondary)
                }
            } header: { Text("Search").sectionText() } footer: {
                Text("Only the name you type is sent to Open-Meteo's place search.").sectionText()
            }
        }
        .searchable(text: $query, prompt: "City or town")
        .task(id: query) {
            guard query.trimmingCharacters(in: .whitespaces).count >= 2 else { results = []; return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            searching = true
            defer { searching = false }
            do { results = try await app.weather.search(query) } catch {
                guard !Task.isCancelled else { return }
                self.error = (error as? LocalizedError)?.errorDescription ?? "The search did not work. Check the connection."
            }
        }
        .navigationTitle("Weather place")
        .errorAlert($error)
    }
}
