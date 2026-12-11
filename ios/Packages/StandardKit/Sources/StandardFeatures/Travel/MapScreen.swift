import MapKit
import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// The map: designs, search, saved destinations, routes and offline areas.
struct MapScreen: View {
    @Environment(AppModel.self) private var app

    @State private var position: MapCameraPosition = .automatic
    @State private var visibleRegion: MKCoordinateRegion?
    @State private var selection: String?
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var searching = false
    @State private var route: MKRoute?
    @State private var transitETA: MKDirections.ETAResponse?
    @State private var travelMode: TravelMode = .walking
    @State private var routing = false
    @State private var sheet: Sheet?
    @State private var error: String?

    enum TravelMode: String, CaseIterable, Identifiable {
        case walking, driving, transit
        var id: String { rawValue }
        var title: String { self == .walking ? "Walk" : self == .driving ? "Drive" : "Transit" }
        var symbol: String { self == .walking ? "figure.walk" : self == .driving ? "car.fill" : "tram.fill" }
    }

    enum Sheet: String, Identifiable { case themes, places, offline, saveOffline; var id: String { rawValue } }

    var body: some View {
        let services = PlaceServices.shared(app)
        let theme = MapTheme.theme(id: app.preferences.mapThemeID)
        let places = app.preferences.savedPlaces
        let stops = transitStops
            Map(position: $position, selection: $selection) {
                UserAnnotation()
                ForEach(places) { place in
                    Marker(place.name, systemImage: "star.fill", coordinate: place.coordinate)
                        .tint(.yellow)
                        .tag("place:\(place.id)")
                }
                ForEach(Array(results.enumerated()), id: \.offset) { index, item in
                    Marker(item: item).tag("result:\(index)")
                }
                ForEach(stops) { stop in
                    if let coordinate = stop.coordinate {
                        Annotation(stop.name, coordinate: coordinate) {
                            Image(systemName: "tram.circle.fill").font(.title3).foregroundStyle(.white, .blue)
                        }
                        .tag("stop:\(stop.id)")
                    }
                }
                if let route {
                    MapPolyline(route.polyline).stroke(StandardColor.accent, lineWidth: 6)
                }
            }
            .mapStyle(mapStyle(theme))
            .mapControls {
                MapUserLocationButton()
                MapCompass()
                MapPitchToggle()
                MapScaleView()
            }
            .environment(\.colorScheme, theme.dark ? .dark : .light)
            .mapTreatment(theme)
            .onMapCameraChange(frequency: .onEnd) { context in visibleRegion = context.region }
        .ignoresSafeArea(edges: .bottom)
        .safeAreaInset(edge: .bottom) { bottomPanel(services: services) }
        .searchable(text: $query, prompt: "Search places")
        .onSubmit(of: .search) { Task { await search() } }
        .onChange(of: query) { _, text in if text.isEmpty { results = []; clearRoute() } }
        .onChange(of: selection) { _, _ in clearRoute() }
        .navigationTitle("Map")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Design", systemImage: "paintpalette") { sheet = .themes }
                    Button("Saved places", systemImage: "star") { sheet = .places }
                    Button("Offline maps", systemImage: "arrow.down.circle") { sheet = .offline }
                    Button("Save this area offline", systemImage: "square.and.arrow.down") { sheet = .saveOffline }
                    Divider()
                    Button("Show my location", systemImage: "location") { Task { await locate(services) } }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Map options")
                .accessibilityIdentifier("map.options")
            }
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .themes: MapThemePicker().presentationDetents([.medium, .large])
            case .places: SavedPlacesView { place in
                    position = .region(MKCoordinateRegion(center: place.coordinate, latitudinalMeters: 1500, longitudinalMeters: 1500))
                    selection = "place:\(place.id)"
                }
            case .offline: OfflineMapsView(store: services.offline)
            case .saveOffline: SaveOfflineAreaView(store: services.offline, center: visibleRegion?.center ?? services.location.location?.coordinate,
                                                   theme: theme)
            }
        }
        .errorAlert($error)
    }

    // MARK: Bottom panel

    @ViewBuilder
    private func bottomPanel(services: PlaceServices) -> some View {
        if let target = selectedTarget {
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(target.name).font(StandardFont.headline)
                        if let detail = target.detail { Text(detail).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary).lineLimit(2) }
                        if let here = services.location.location {
                            Text(Self.distance(here.coordinate, target.coordinate)).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                        }
                    }
                    Spacer()
                    Button { selection = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(StandardColor.textTertiary) }
                        .accessibilityLabel("Close")
                }
                Picker("Travel by", selection: $travelMode) {
                    ForEach(TravelMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: travelMode) { _, _ in clearRoute() }
                if let route {
                    Text("\(DurationText.hoursMinutes(route.expectedTravelTime)) · \(Self.meters(route.distance))")
                        .font(StandardFont.headline)
                } else if let eta = transitETA {
                    Text("About \(DurationText.hoursMinutes(eta.expectedTravelTime)) by public transport, arriving \(eta.expectedArrivalDate.formatted(date: .omitted, time: .shortened))")
                        .font(StandardFont.callout)
                }
                HStack {
                    Button(routing ? "Finding route…" : "Route", systemImage: "arrow.triangle.turn.up.right.diamond") {
                        Task { await findRoute(to: target, services: services) }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(routing)
                    if !target.isSaved {
                        Button("Save", systemImage: "star") { savePlace(target) }.buttonStyle(SecondaryButtonStyle())
                    }
                    Button("Maps", systemImage: "map") { openInMaps(target) }.buttonStyle(SecondaryButtonStyle())
                        .accessibilityLabel("Open in Apple Maps")
                }
            }
            .padding(StandardSpacing.m)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            .padding(.horizontal, StandardSpacing.s)
            .padding(.bottom, StandardSpacing.s)
        } else if !results.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: StandardSpacing.s) {
                    ForEach(Array(results.prefix(10).enumerated()), id: \.offset) { index, item in
                        Button { selection = "result:\(index)" } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name ?? "Place").font(StandardFont.callout.weight(.semibold)).lineLimit(1)
                                Text(item.placemark.title ?? "").font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary).lineLimit(1)
                            }
                            .frame(width: 180, alignment: .leading)
                            .padding(StandardSpacing.s)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, StandardSpacing.s)
            }
            .padding(.bottom, StandardSpacing.s)
        } else if searching {
            ProgressView().padding().background(.regularMaterial, in: Capsule()).padding(.bottom, StandardSpacing.s)
        }
    }

    // MARK: Selection

    struct Target {
        let name: String
        let detail: String?
        let coordinate: CLLocationCoordinate2D
        let mapItem: MKMapItem
        let isSaved: Bool
    }

    private var selectedTarget: Target? {
        guard let selection else { return nil }
        if selection.hasPrefix("place:"), let place = app.preferences.savedPlaces.first(where: { "place:\($0.id)" == selection }) {
            return Target(name: place.name, detail: place.detail, coordinate: place.coordinate,
                          mapItem: MKMapItem(placemark: MKPlacemark(coordinate: place.coordinate)), isSaved: true)
        }
        if selection.hasPrefix("result:"), let index = Int(selection.dropFirst(7)), results.indices.contains(index) {
            let item = results[index]
            return Target(name: item.name ?? "Place", detail: item.placemark.title, coordinate: item.placemark.coordinate,
                          mapItem: item, isSaved: false)
        }
        if selection.hasPrefix("stop:"), let stop = transitStops.first(where: { "stop:\($0.id)" == selection }), let coordinate = stop.coordinate {
            return Target(name: stop.name, detail: "Stop", coordinate: coordinate,
                          mapItem: MKMapItem(placemark: MKPlacemark(coordinate: coordinate)), isSaved: false)
        }
        return nil
    }

    private var transitStops: [TransitStop] {
        var seen = Set<String>()
        return app.transit.routes.flatMap { [$0.from, $0.to] }.filter { $0.coordinate != nil && seen.insert($0.id).inserted }
    }

    // MARK: Actions

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        searching = true
        defer { searching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let visibleRegion { request.region = visibleRegion }
        do {
            let response = try await MKLocalSearch(request: request).start()
            results = response.mapItems
            selection = nil
            if results.count == 1 { selection = "result:0" }
            position = .automatic
        } catch {
            results = []
            self.error = "Nothing found for “\(text)”."
        }
    }

    private func locate(_ services: PlaceServices) async {
        if let location = await services.location.currentLocation() {
            position = .region(MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 1500, longitudinalMeters: 1500))
        } else if services.location.isDenied {
            error = "Location is off for STANDARD. Turn it on in the Settings app → STANDARD → Location."
        }
    }

    private func findRoute(to target: Target, services: PlaceServices) async {
        routing = true
        defer { routing = false }
        clearRoute()
        guard await services.location.currentLocation() != nil else {
            error = services.location.isDenied ? "Routes start where you are. Turn on location for STANDARD in the Settings app."
                                               : "Your location is not available right now."
            return
        }
        let request = MKDirections.Request()
        request.source = MKMapItem.forCurrentLocation()
        request.destination = target.mapItem
        do {
            switch travelMode {
            case .walking, .driving:
                request.transportType = travelMode == .walking ? .walking : .automobile
                let response = try await MKDirections(request: request).calculate()
                route = response.routes.first
                if let route { position = .rect(route.polyline.boundingMapRect.insetBy(dx: -800, dy: -800)) }
            case .transit:
                request.transportType = .transit
                transitETA = try await MKDirections(request: request).calculateETA()
            }
        } catch {
            self.error = travelMode == .transit
                ? "No public transport estimate here. Try Apple Maps, or save a trip in Travel for live departures."
                : "No route found."
        }
    }

    private func clearRoute() {
        route = nil
        transitETA = nil
    }

    private func savePlace(_ target: Target) {
        let place = Place(name: target.name, detail: target.detail, latitude: target.coordinate.latitude, longitude: target.coordinate.longitude)
        guard place.isValid else { return }
        app.preferences.savedPlaces.append(place)
        selection = "place:\(place.id)"
    }

    private func openInMaps(_ target: Target) {
        let mode: String = switch travelMode {
        case .walking: MKLaunchOptionsDirectionsModeWalking
        case .driving: MKLaunchOptionsDirectionsModeDriving
        case .transit: MKLaunchOptionsDirectionsModeTransit
        }
        target.mapItem.name = target.mapItem.name ?? target.name
        target.mapItem.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: mode])
    }

    // MARK: Style

    private func mapStyle(_ theme: MapTheme) -> MapStyle {
        let elevation: MapStyle.Elevation = theme.realisticElevation ? .realistic : .automatic
        switch theme.base {
        case .standard: return .standard(elevation: elevation, pointsOfInterest: .all)
        case .muted: return .standard(elevation: elevation, emphasis: .muted)
        case .imagery: return .imagery(elevation: elevation)
        case .hybrid: return .hybrid(elevation: elevation)
        }
    }

    static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> String {
        meters(CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))) + " away"
    }

    static func meters(_ value: CLLocationDistance) -> String {
        Measurement(value: value, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
    }
}

extension Place {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

extension TransitStop {
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude, latitude != 0 || longitude != 0 else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

extension View {
    /// The design's colour treatment on top of the rendered map.
    @ViewBuilder
    func mapTreatment(_ theme: MapTheme) -> some View {
        if theme.hasColorTreatment {
            self.modifier(MapTreatment(theme: theme))
        } else {
            self
        }
    }
}

private struct MapTreatment: ViewModifier {
    let theme: MapTheme

    func body(content: Content) -> some View {
        let tinted = content
            .grayscale(theme.grayscale)
            .hueRotation(.degrees(theme.hueRotation))
            .saturation(theme.saturation)
            .contrast(theme.contrast)
            .brightness(theme.brightness)
            .colorMultiply(theme.tintHex.map { StandardColor.category($0) } ?? .white)
        if theme.inverted {
            content
                .colorInvert()
                .grayscale(theme.grayscale)
                .hueRotation(.degrees(theme.hueRotation))
                .saturation(theme.saturation)
                .contrast(theme.contrast)
                .brightness(theme.brightness)
                .colorMultiply(theme.tintHex.map { StandardColor.category($0) } ?? .white)
        } else {
            tinted
        }
    }
}
