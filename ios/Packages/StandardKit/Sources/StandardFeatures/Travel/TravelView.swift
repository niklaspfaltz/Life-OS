import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Travel: saved public transport trips with live departures (Switzerland), tied to calendar
/// entries if you like ("after football, the bus home"), and the map.
struct TravelView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editing: TransitRoute?
    @State private var creating = false
    @State private var pendingDelete: TransitRoute?
    @State private var now = Date()

    var body: some View {
        let routes = app.transit.orderedRoutes(events: app.upcomingEvents(hours: 7 * 24), now: now)
        List {
            Section {
                NavigationLink { MapScreen() } label: {
                    HStack(spacing: StandardSpacing.s) {
                        if !typeSize.isAccessibilitySize {
                            Image(systemName: "map").accessibilityHidden(true)
                        }
                        Text("Map")
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)
                    }
                    .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 0)
                }
                .accessibilityIdentifier("travel.map")
            } footer: {
                Text("Search places, find a route, save destinations, pick a design and keep areas for offline use.").sectionText()
            }
            if routes.isEmpty {
                EmptyStateView(symbol: "tram", title: "No trips yet",
                               message: "Save a trip like “football → home” and see the next departures with live delays, right when training ends.",
                               actionTitle: "New trip") { creating = true }
                    .listRowBackground(Color.clear)
            } else {
                ForEach(routes) { route in
                    RouteCard(route: route, now: now, onEdit: { editing = route }, onDelete: { pendingDelete = route })
                }
            }
            Section {
            } footer: {
                Text("Timetable and live delays from transport.opendata.ch (all Swiss operators). For saved trips only the stops and the time are sent; for directions on the map, the start and destination rounded to about 100 m.")
                    .sectionText()
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .navigationTitle("Travel")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(StandardColor.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .refreshable { await refreshAll(force: true) }
        .task(id: app.transit.routes) {
            // Live delays while the screen is open; answers under a minute old are reused.
            while !Task.isCancelled {
                now = Date()
                await refreshAll(force: false)
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { AddButton(label: "New trip") { creating = true } } }
        .sheet(isPresented: $creating) { RouteEditor(route: nil) }
        .sheet(item: $editing) { RouteEditor(route: $0) }
        .confirmationDialog("Delete this trip?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let route = pendingDelete { app.transit.delete(route) }
                pendingDelete = nil
            }
        } message: { Text(pendingDelete?.name ?? "") }
    }

    private func refreshAll(force: Bool) async {
        let events = app.upcomingEvents(hours: 7 * 24)
        for route in app.transit.routes { await app.transit.refresh(route, events: events, force: force) }
    }
}

struct RouteCard: View {
    @Environment(AppModel.self) private var app
    let route: TransitRoute
    let now: Date
    var onEdit: () -> Void = {}
    var onDelete: () -> Void = {}

    var body: some View {
        let state = app.transit.state(for: route)
        let shown = state.connections.filter { $0.departure.best > now.addingTimeInterval(-30) }
        Section {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(route.name).font(StandardFont.headline)
                    Spacer()
                    if state.isLoading { ProgressView().controlSize(.small) }
                    Menu {
                        Button("Edit", systemImage: "pencil") { onEdit() }
                        Button("Delete", systemImage: "trash", role: .destructive) { onDelete() }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .foregroundStyle(StandardColor.textSecondary)
                        .accessibilityLabel("Options for \(route.name)")
                }
                Text("\(route.from.name) → \(route.to.name)").font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                Text(route.triggerText(state.query)).font(StandardFont.caption).foregroundStyle(StandardColor.accent)
            }
            if let error = state.error {
                Text(error).font(StandardFont.caption).foregroundStyle(StandardColor.warning)
            } else if state.query == nil, route.timing != .now {
                Text("Departures show up once a matching calendar entry is coming up.")
                    .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
            } else if shown.isEmpty, !state.isLoading, state.fetchedAt != nil {
                Text(state.query?.isArrivalTime == true ? "No remaining ride arrives before the event. Check later departures below." : "No connections found for this time.").font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
            }
            ForEach(shown) { connection in
                TransitConnectionRow(connection: connection, now: now, walkMinutes: 0)
            }
            NavigationLink {
                Timetable(route: route, initial: state.query)
            } label: {
                Label("More connections or another time", systemImage: "clock")
            }
            if let fetched = state.fetchedAt {
                Text("Updated \(fetched.formatted(date: .omitted, time: .shortened))")
                    .font(StandardFont.caption).foregroundStyle(StandardColor.textTertiary)
            }
        }
    }
}

/// The next event-linked journey, even when the event is several days away.
struct TransitHomeCard: View {
    @Environment(AppModel.self) private var app
    let now: Date

    var body: some View {
        let events = app.upcomingEvents(hours: 7 * 24, now: now)
        let active = app.transit.orderedRoutes(events: events, now: now).compactMap { route -> (TransitRoute, TransitQuery)? in
            guard route.timing != .now, let query = TransitPlanner.query(for: route, events: events, now: now) else { return nil }
            return (route, query)
        }
        let next = active.first { route, query in
            let state = app.transit.state(for: route)
            return state.query?.event == query.event && state.connections.contains { $0.departure.best >= now }
        }
        if let first = next ?? active.first {
            let route = first.0
            let query = first.1
            let state = app.transit.state(for: route)
            let rides = state.query?.event == query.event ? TransitPlanner.upcoming(state.connections, now: now, limit: 2) : []
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                SectionHeader("Your ride", actionTitle: "Travel") { app.pendingDeepLink = .module(.travel) }
                StandardCard(padding: StandardSpacing.s) {
                    VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                        Text(route.triggerText(query)).font(StandardFont.caption).foregroundStyle(StandardColor.accent)
                        Text("\(route.from.name) → \(route.to.name)").font(StandardFont.callout)
                        if let error = state.error {
                            Text(error).font(StandardFont.caption).foregroundStyle(StandardColor.warning)
                        } else if rides.isEmpty {
                            Text(state.isLoading ? "Looking up connections…" : "No matching departures. Open Travel to check other times.")
                                .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                        }
                        ForEach(rides) { connection in
                            TransitConnectionRow(connection: connection, now: now, walkMinutes: 0)
                        }
                    }
                }
            }
            .task(id: "\(route.id)-\(Int(now.timeIntervalSince1970 / 60))") {
                await app.transit.refresh(route, events: events, now: now)
            }
        }
    }
}

private struct Timetable: View {
    @Environment(AppModel.self) private var app
    let route: TransitRoute
    @State private var time: Date
    @State private var arrival: Bool
    @State private var rides: [TransitConnection] = []
    @State private var page = 0
    @State private var loading = false
    @State private var message: String?
    @State private var exhausted = false

    init(route: TransitRoute, initial: TransitQuery?) {
        self.route = route
        _time = State(initialValue: initial?.time ?? Date())
        _arrival = State(initialValue: initial?.isArrivalTime ?? false)
    }

    var body: some View {
        let query = TransitQuery(time: time, isArrivalTime: arrival)
        List {
            Section {
                Picker("Time", selection: $arrival) {
                    Text("Depart at").tag(false)
                    Text("Arrive by").tag(true)
                }.pickerStyle(.segmented)
                DatePicker("When", selection: $time)
                Button("Leave now") { arrival = false; time = Date() }
            }
            Section {
                ForEach(rides) { ride in TransitConnectionRow(connection: ride, now: Date()) }
                if let message { Text(message).foregroundStyle(StandardColor.textSecondary) }
                if loading { ProgressView() }
                else if !exhausted {
                    Button(arrival ? "Earlier connections" : "More connections") { page += 1 }
                }
            } header: { Text("\(route.from.name) → \(route.to.name)") }
        }
        .standardScreen()
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: query) { _, _ in page = 0 }
        .task(id: Request(query: query, page: page)) {
            let current = page
            if current == 0 { rides = []; exhausted = false }
            message = nil
            loading = true
            defer { if !Task.isCancelled { loading = false } }
            do {
                try await Task.sleep(for: .milliseconds(350))
                let batch = try await app.transit.connections(for: route, query: query, page: arrival ? -current : current)
                let result = batch.filter { TransitPlanner.matchesTime($0, query: query) }
                try Task.checkCancellation()
                let existing = Set(rides.map(\.id))
                let fresh = result.filter { !existing.contains($0.id) }
                rides = (rides + fresh).sorted { $0.departure.best < $1.departure.best }
                exhausted = batch.isEmpty || current >= 10
                if fresh.isEmpty { message = exhausted ? "No more connections at this time." : "No matching connections on this page." }
            } catch {
                if !Task.isCancelled { message = "Could not load connections. Try another time." }
            }
        }
    }

    private struct Request: Hashable {
        let query: TransitQuery
        let page: Int
    }
}
