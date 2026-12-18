import AppIntents
import SwiftUI
import UIKit
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import StandardShared

/// Settings → Standby: which pages, opening it with the charger (in the app and with a
/// Shortcuts automation), links, night dimming, world clock cities, weather place.
struct StandbySettingsView: View {
    @Environment(AppModel.self) private var app
    /// False inside standby itself, which is already running.
    var showsStart = true
    @State private var addingZone = false
    @State private var copied: String?

    var body: some View {
        @Bindable var preferences = app.preferences
        Form {
            if showsStart {
            Section {
                Button { StandbyPresenter.shared.show(page: nil, app: app) } label: {
                    Label("Start standby", systemImage: "play.rectangle")
                }
                .accessibilityIdentifier("standby.start")
            } footer: {
                Text("Leave your iPhone or iPad on a stand. The screen stays on while standby is open. Swipe between pages, tap for controls. On iPhone it opens sideways (see Display below).")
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
                Toggle(isOn: $preferences.standby.openWhenCharging) {
                    Label("Open when plugged in", systemImage: "bolt")
                }
                .accessibilityIdentifier("standby.openWhenCharging")
                Toggle(isOn: $preferences.standby.closeWhenUnplugged) {
                    Label("Close when unplugged", systemImage: "powerplug")
                }
            } header: { Text("Charger").sectionText() } footer: {
                Text("iOS tells an app about the charger only while the app is open. To open standby every time you plug in, also when Life OS is closed, add the automation below once.")
                    .sectionText()
            }

            Section {
                ShortcutsLink()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                VStack(alignment: .leading, spacing: StandardSpacing.s) {
                    step(1, "In Shortcuts, open Automation and tap +.")
                    step(2, "Choose Charger, then Is Connected and Run Immediately.")
                    step(3, "Tap New Blank Automation, add the Open Standby action from Life OS and pick a screen.")
                }
                .padding(.vertical, StandardSpacing.xs)
            } header: { Text("Open with the charger").sectionText() } footer: {
                Text("The button opens the Life OS actions in Shortcuts: Open Standby is there for every screen, ready for automations, the home screen or Siri (“Start standby in Life OS”). If iPhone is locked when you plug it in, unlock it and standby is there. Apple's own StandBy, shown while locked on its side, is separate.")
                    .sectionText()
            }

            Section {
                linkRow(title: "Standby", symbol: "display", link: .standby(page: nil))
                ForEach(StandbyPage.allCases) { page in
                    linkRow(title: page.title, symbol: page.symbol, link: .standby(page: page))
                }
            } header: { Text("Links").sectionText() } footer: {
                Text("Each link opens standby at that screen, also screens switched off above. Use it in Shortcuts with Open URLs, or anywhere links open apps.")
                    .sectionText()
            }

            Section {
                Toggle("Always landscape", isOn: $preferences.standby.alwaysLandscape)
                    .accessibilityIdentifier("standby.alwaysLandscape")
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
                Text("Always landscape turns iPhone sideways for standby, also with Portrait Orientation Lock on. At night the screen turns dim red so it does not light up the room.").sectionText()
            }

            Section {
                NavigationLink {
                    WeatherPlaceView()
                } label: {
                    LabeledContent("Weather place", value: app.weather.followsLocation ? "Where you are" : (app.weather.place?.name ?? "Off"))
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
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: StandardSpacing.s) {
            Text("\(number)").font(StandardFont.caption.monospacedDigit()).foregroundStyle(StandardColor.textSecondary)
                .frame(width: 16, alignment: .leading)
            Text(text).font(StandardFont.callout)
        }
    }

    private func linkRow(title: String, symbol: String, link: DeepLink) -> some View {
        let text = link.url.absoluteString
        return HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(text).font(StandardFont.caption.monospaced()).foregroundStyle(StandardColor.textSecondary)
                        .textSelection(.enabled)
                }
            } icon: { Image(systemName: symbol) }
            Spacer()
            Button {
                UIPasteboard.general.string = text
                copied = text
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    if copied == text { copied = nil }
                }
            } label: {
                Image(systemName: copied == text ? "checkmark" : "doc.on.doc")
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(copied == text ? "Copied" : "Copy link for \(title)")
        }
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

/// Where the weather is for: where the device is, or a city chosen by name (no location
/// permission needed for that).
struct WeatherPlaceView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var searching = false
    @State private var error: String?

    var body: some View {
        let weather = app.weather
        List {
            if weather.canFollowLocation {
                Section {
                    Button {
                        Task { await weather.followLocation() }
                    } label: {
                        HStack(spacing: StandardSpacing.s) {
                            Label("Where you are", systemImage: "location.fill")
                                .foregroundStyle(StandardColor.textPrimary)
                            Spacer(minLength: StandardSpacing.xs)
                            if weather.isLocating {
                                ProgressView()
                            } else if weather.followsLocation, !weather.locationDenied {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(StandardColor.accent)
                                    .accessibilityLabel("On")
                            }
                        }
                    }
                    .accessibilityIdentifier("weather.followLocation")
                    if weather.locationDenied {
                        Text("Life OS may not use your location. Allow it in the Settings app, or choose a city below.")
                            .font(StandardFont.callout)
                            .foregroundStyle(StandardColor.textSecondary)
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                } header: { Text("Location").sectionText() } footer: {
                    Text("Life OS finds your position when you open it, rounds it to about a kilometre and sends only that to Open-Meteo.")
                        .sectionText()
                }
            }
            if let place = weather.place {
                Section {
                    LabeledContent(place.name, value: place.detail ?? "")
                    if let report = weather.report {
                        LabeledContent("Now", value: "\(WeatherStandbyPage.degrees(report.temperature)) · \(report.condition.title)")
                    } else if let message = weather.lastError {
                        Text(message).font(StandardFont.caption).foregroundStyle(StandardColor.warning)
                    }
                    Button("Turn weather off", role: .destructive) { weather.turnOff() }
                } header: { Text(weather.followsLocation ? "Last position" : "Chosen city").sectionText() }
            }
            Section {
                if searching { ProgressView() }
                ForEach(results) { place in
                    Button {
                        weather.choose(place)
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
            } header: { Text("A city").sectionText() } footer: {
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
        .navigationTitle("Weather")
        .errorAlert($error)
    }
}
