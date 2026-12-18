import MapKit
import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// The map: designs, search, saved destinations, directions on foot, by car and by public
/// transport (which bus or train, from which platform, with live delays), step-by-step
/// navigation and offline areas.
struct MapScreen: View {
    @Environment(AppModel.self) private var app

    @State private var position: MapCameraPosition = .automatic
    @State private var visibleRegion: MKCoordinateRegion?
    @State private var selection: String?
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var transitTime = Date()
    @State private var transitLimit = 5
    @State private var results: [MKMapItem] = []
    @State private var searching = false
    @State private var travelMode: TravelMode = .walking
    @State private var sheet: Sheet?
    @State private var error: String?
    // Directions to the selected place, once asked for.
    @State private var showsDirections = false
    @State private var origin: GeoPoint?
    @State private var routes: [TravelMode: MKRoute] = [:]
    @State private var routeSteps: [TravelMode: [NavStep]] = [:]
    @State private var loading: Set<TravelMode> = []
    @State private var plan: TransitPlan?
    @State private var planProblem: String?
    @State private var chosenTrip: String?
    @State private var showsTripSteps = false
    @State private var preparing = false
    @State private var navigation: NavigationSession?
    @State private var now = Date()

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
                    .tint(.indigo)
                    .tag("place:\(place.id)")
            }
            ForEach(Array(results.enumerated()), id: \.offset) { index, item in
                Marker(item: item).tag("result:\(index)")
            }
            ForEach(stops) { stop in
                if let coordinate = stop.coordinate {
                    Annotation(stop.name, coordinate: coordinate) {
                        Image(systemName: "tram.fill").font(.headline).foregroundStyle(.white)
                            .padding(7).background(.blue, in: Circle())
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .shadow(color: .black.opacity(0.4), radius: 3)
                    }
                    .tag("stop:\(stop.id)")
                }
            }
            if showsDirections {
                if travelMode == .transit {
                    RouteOverlay(steps: tripSteps)
                } else if let steps = routeSteps[travelMode] {
                    RouteOverlay(steps: steps)
                }
            }
        }
        .mapStyle(theme.mapStyle)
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
        .safeAreaInset(edge: .top) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(StandardColor.textSecondary)
                TextField("Search places", text: $query)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .onSubmit { Task { await search() } }
                if !query.isEmpty {
                    Button { query = ""; selection = nil } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel("Clear search")
                }
            }
            .foregroundStyle(StandardColor.textPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(StandardColor.surface, in: RoundedRectangle(cornerRadius: 16))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
            .padding(.horizontal).padding(.vertical, 6)
        }
        .onChange(of: query) { _, text in
            if text.isEmpty {
                results = []
                resetDirections()
            }
        }
        .onChange(of: selection) { _, _ in
            resetDirections()
            if let target = selectedTarget {
                searchFocused = false
                center(on: target.coordinate)
            }
        }
        .onChange(of: travelMode) { _, mode in
            guard showsDirections, let target = selectedTarget else { return }
            Task { await load(mode, to: target) }
        }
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
                    center(on: place.coordinate)
                    selection = "place:\(place.id)"
                }
            case .offline: OfflineMapsView(store: services.offline)
            case .saveOffline: SaveOfflineAreaView(store: services.offline, center: visibleRegion?.center ?? services.location.location?.coordinate,
                                                   theme: theme)
            }
        }
        .fullScreenCover(item: $navigation) { session in
            NavigationScreen(session: session, location: services.location, theme: theme)
        }
        .errorAlert($error)
    }

    // MARK: Bottom panel

    @ViewBuilder
    private func bottomPanel(services: PlaceServices) -> some View {
        if let target = selectedTarget {
            placeCard(target, services: services)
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
                            .background(StandardColor.surface, in: RoundedRectangle(cornerRadius: 14))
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

    private func placeCard(_ target: Target, services: PlaceServices) -> some View {
        VStack(alignment: .leading, spacing: StandardSpacing.s) {
            HStack(alignment: .top, spacing: StandardSpacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(target.name).font(StandardFont.title).lineLimit(2)
                    if let detail = target.detail {
                        Text(detail).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary).lineLimit(2)
                    }
                    if let here = services.location.location {
                        Text(Self.distance(here.coordinate, target.coordinate)).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                    }
                }
                Spacer(minLength: 0)
                Button { selection = nil } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(StandardFont.title)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(StandardColor.textTertiary)
                }
                .accessibilityLabel("Close")
                .accessibilityIdentifier("map.place.close")
            }
            if showsDirections {
                modePicker
                directionsContent
            }
            actions(target, services: services)
        }
        .padding(StandardSpacing.m)
        .background(StandardColor.surface, in: RoundedRectangle(cornerRadius: StandardRadius.sheet, style: .continuous))
        .shadow(color: Color.black.opacity(0.15), radius: 18, y: 6)
        .padding(.horizontal, StandardSpacing.s)
        .padding(.bottom, StandardSpacing.s)
    }

    private func actions(_ target: Target, services: PlaceServices) -> some View {
        HStack(spacing: StandardSpacing.xs) {
            if showsDirections {
                Button(preparing ? "Starting…" : "Go", systemImage: "location.north.fill") { Task { await go(to: target) } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!canGo || preparing)
                    .accessibilityHint("Starts step-by-step directions")
                    .accessibilityIdentifier("map.go")
            } else {
                Button("Directions") {
                    Task { await showDirections(to: target, services: services) }
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("map.directions")
            }
            if !target.isSaved {
                Button { savePlace(target) } label: { Image(systemName: "star").frame(width: 44, height: 44) }
                    .accessibilityLabel("Save place")
            }
            Button { openInMaps(target) } label: { Image(systemName: "map").frame(width: 44, height: 44) }
                .accessibilityLabel("Open in Apple Maps")
        }
    }

    private var modePicker: some View {
        HStack(spacing: StandardSpacing.xs) {
            ForEach(TravelMode.allCases) { mode in
                let selected = travelMode == mode
                Button { travelMode = mode } label: {
                    VStack(spacing: 2) {
                        Image(systemName: mode.symbol).font(StandardFont.headline)
                        Text(modeTime(mode)).font(StandardFont.caption.monospacedDigit()).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.vertical, StandardSpacing.xxs)
                    .foregroundStyle(selected ? StandardColor.background : StandardColor.textPrimary)
                    .background(selected ? StandardColor.charcoal : StandardColor.surface,
                                in: RoundedRectangle(cornerRadius: StandardRadius.medium, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(mode.title), \(modeTime(mode))")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("map.mode.\(mode.rawValue)")
            }
        }
    }

    private func modeTime(_ mode: TravelMode) -> String {
        if loading.contains(mode) { return "…" }
        switch mode {
        case .walking, .driving:
            return routes[mode].map { DurationText.hoursMinutes($0.expectedTravelTime) } ?? mode.title
        case .transit:
            if let trip = chosenItinerary { return DurationText.hoursMinutes(trip.duration) }
            return planProblem == nil ? mode.title : "–"
        }
    }

    @ViewBuilder
    private var directionsContent: some View {
        switch travelMode {
        case .walking, .driving:
            if let route = routes[travelMode] {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: StandardSpacing.xs) {
                        Text(DurationText.hoursMinutes(route.expectedTravelTime)).font(StandardFont.metric)
                        Text(Self.meters(route.distance)).font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                        Spacer(minLength: 0)
                        Text("Arrive \(now.addingTimeInterval(route.expectedTravelTime).formatted(date: .omitted, time: .shortened))")
                            .font(StandardFont.callout)
                            .foregroundStyle(StandardColor.textSecondary)
                    }
                    if !route.name.isEmpty {
                        Text("Via \(route.name)").font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary).lineLimit(1)
                    }
                    ForEach(route.advisoryNotices, id: \.self) { notice in
                        Label(notice, systemImage: "exclamationmark.triangle").font(StandardFont.caption).foregroundStyle(StandardColor.warning)
                    }
                }
                .accessibilityElement(children: .combine)
            } else if loading.contains(travelMode) {
                loadingRow("Finding the route…")
            }
        case .transit:
            transitContent
        }
    }

    @ViewBuilder
    private var transitContent: some View {
        if !showsTripSteps {
            HStack {
                DatePicker("Leave", selection: $transitTime, in: Date.now.addingTimeInterval(-60)...)
                    .labelsHidden().accessibilityLabel("Departure time")
                Button("Find") { updateTransit(limit: 5) }
                    .disabled(loading.contains(.transit))
            }
        }
        if loading.contains(.transit) {
            loadingRow("Finding connections…")
        } else if let plan {
            if showsTripSteps {
                VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                    Button { showsTripSteps = false } label: {
                        Label("All connections", systemImage: "chevron.left").font(StandardFont.callout.weight(.medium))
                    }
                    .accessibilityIdentifier("map.trip.back")
                    ViewThatFits(in: .vertical) {
                        TripTimeline(steps: tripSteps)
                        ScrollView { TripTimeline(steps: tripSteps) }
                    }
                    .frame(maxHeight: 300)
                }
            } else {
                ViewThatFits(in: .vertical) {
                    tripList(plan)
                    ScrollView { tripList(plan) }
                }
                .frame(maxHeight: 280)
            }
            Text("Swiss timetable with live delays (transport.opendata.ch). Start and destination are sent rounded to about 100 m.")
                .font(StandardFont.caption)
                .foregroundStyle(StandardColor.textSecondary)
        } else if let planProblem {
            Text(planProblem).font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
        }
    }

    private func updateTransit(limit: Int) {
        guard let target = selectedTarget else { return }
        transitLimit = limit
        plan = nil
        chosenTrip = nil
        Task { await load(.transit, to: target) }
    }

    private func tripList(_ plan: TransitPlan) -> some View {
        VStack(spacing: StandardSpacing.xs) {
            ForEach(plan.itineraries) { trip in
                Button {
                    chosenTrip = trip.id
                    showsTripSteps = true
                    fit(tripSteps.flatMap(\.path))
                } label: {
                    TripRow(trip: trip, now: now, selected: trip.id == chosenItinerary?.id)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows the steps and the way on the map")
            }
            if transitLimit < 16 {
                Button("More connections") { updateTransit(limit: min(16, transitLimit + 6)) }
                    .padding(.vertical, 6)
            }
        }
    }

    private func loadingRow(_ text: String) -> some View {
        HStack(spacing: StandardSpacing.xs) {
            ProgressView()
            Text(text).font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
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

    /// The trip chosen in the list (the next one to leave until another is picked).
    private var chosenItinerary: TransitItinerary? {
        plan?.itineraries.first { $0.id == chosenTrip } ?? plan?.itineraries.first
    }

    /// The chosen trip step by step, also drawn on the map.
    private var tripSteps: [NavStep] {
        guard let plan, let trip = chosenItinerary, let origin, let target = selectedTarget else { return [] }
        return TransitSteps.steps(for: trip, from: origin, to: GeoPoint(target.coordinate), destinationName: target.name,
                                  stopPoints: plan.stopPoints)
    }

    private var canGo: Bool {
        travelMode == .transit ? chosenItinerary != nil : routeSteps[travelMode] != nil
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
            guard query.trimmingCharacters(in: .whitespaces) == text else { return }
            searchFocused = false
            results = response.mapItems
            selection = nil
            if results.count == 1 { selection = "result:0" }
            if results.count == 1, let first = results.first { center(on: first.placemark.coordinate) }
            else { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.4)) { position = .automatic } }
        } catch {
            guard query.trimmingCharacters(in: .whitespaces) == text else { return }
            results = []
            self.error = "Nothing found for “\(text)”."
        }
    }

    private func center(on coordinate: CLLocationCoordinate2D) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.48)) {
            position = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 1200, longitudinalMeters: 1200))
        }
    }

    private func locate(_ services: PlaceServices) async {
        if let location = await services.location.currentLocation() {
            center(on: location.coordinate)
        } else if services.location.isDenied {
            error = "Location is off for Life OS. Turn it on in the Settings app → Life OS → Location."
        }
    }

    /// Asks for the location once, then finds the way for the chosen mode, and the other way
    /// along the streets for its time. Public transport is only asked when it is chosen.
    private func showDirections(to target: Target, services: PlaceServices) async {
        guard let here = await services.location.currentLocation() else {
            error = services.location.isDenied ? "Directions start where you are. Turn on location for Life OS in the Settings app."
                                               : "Your location is not available right now."
            return
        }
        origin = GeoPoint(here.coordinate)
        now = Date()
        showsDirections = true
        await load(travelMode, to: target)
        for mode in [TravelMode.walking, .driving] where mode != travelMode {
            await load(mode, to: target, fit: false)
        }
    }

    private func load(_ mode: TravelMode, to target: Target, fit: Bool = true) async {
        guard let origin, !loading.contains(mode) else { return }
        let asked = selection
        switch mode {
        case .walking, .driving:
            if let steps = routeSteps[mode] {
                if fit { self.fit(steps.flatMap(\.path)) }
                return
            }
            loading.insert(mode)
            defer { loading.remove(mode) }
            do {
                let route = try await Directions.route(from: origin.coordinate, to: target.coordinate, driving: mode == .driving)
                guard selection == asked else { return }
                let steps = Directions.steps(route, driving: mode == .driving, destinationName: target.name)
                routes[mode] = route
                routeSteps[mode] = steps
                if fit, travelMode == mode { self.fit(steps.flatMap(\.path)) }
            } catch {
                if travelMode == mode, selection == asked { self.error = mode == .driving ? "No route by car found." : "No walking route found." }
            }
        case .transit:
            if plan != nil {
                if fit { self.fit(tripSteps.flatMap(\.path)) }
                return
            }
            loading.insert(mode)
            defer { loading.remove(mode) }
            planProblem = nil
            do {
                let found = try await app.transit.plan(from: origin, to: GeoPoint(target.coordinate),
                                                       now: max(Date(), transitTime), limit: transitLimit)
                guard selection == asked else { return }
                plan = found
                chosenTrip = found.itineraries.first?.id
                now = Date()
                if fit { self.fit(tripSteps.flatMap(\.path)) }
            } catch {
                guard selection == asked else { return }
                planProblem = (error as? LocalizedError)?.errorDescription ?? (error as? ToolWriteError)?.message
                    ?? "Connections could not be loaded. Check the connection and try again."
            }
        }
    }

    /// Starts step-by-step directions; for public transport the walks to and from the stops
    /// get street directions first.
    private func go(to target: Target) async {
        switch travelMode {
        case .walking, .driving:
            guard let steps = routeSteps[travelMode] else { return }
            navigation = NavigationSession(mode: travelMode == .driving ? .driving : .walking, steps: steps,
                                           destinationName: target.name, arrival: nil)
        case .transit:
            guard let trip = chosenItinerary else { return }
            preparing = true
            let steps = await Directions.withStreetWalks(tripSteps)
            preparing = false
            guard !steps.isEmpty else { return }
            navigation = NavigationSession(mode: .transit, steps: steps, destinationName: target.name, arrival: trip.arriveAt)
        }
    }

    private func fit(_ points: [GeoPoint]) {
        guard let area = Directions.area(points) else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { position = .rect(area) }
    }

    private func resetDirections() {
        showsDirections = false
        transitTime = Date()
        transitLimit = 5
        origin = nil
        routes = [:]
        routeSteps = [:]
        plan = nil
        planProblem = nil
        chosenTrip = nil
        showsTripSteps = false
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

    // MARK: Formatting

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
