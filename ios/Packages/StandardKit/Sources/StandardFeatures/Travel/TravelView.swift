import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Travel: saved public transport trips with live departures (Switzerland), tied to calendar
/// entries if you like ("after football, the bus home"), and the map.
struct TravelView: View {
    @Environment(AppModel.self) private var app
    @State private var editing: TransitRoute?
    @State private var creating = false
    @State private var pendingDelete: TransitRoute?
    @State private var now = Date()

    var body: some View {
        let routes = app.transit.routes
        List {
            Section {
                NavigationLink { MapScreen() } label: {
                    Label("Map", systemImage: "map")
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
        .refreshable { await refreshAll(force: true) }
        .task {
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
        let events = app.upcomingEvents()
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
                Text("No connections found for this time.").font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
            }
            ForEach(shown) { connection in
                TransitConnectionRow(connection: connection, now: now, walkMinutes: route.timing == .afterEvent ? 0 : route.walkMinutes)
            }
            if let fetched = state.fetchedAt {
                Text("Updated \(fetched.formatted(date: .omitted, time: .shortened))")
                    .font(StandardFont.caption).foregroundStyle(StandardColor.textTertiary)
            }
        }
    }
}

/// On Home: the trip that belongs to an entry ending or starting within the next three hours.
struct TransitHomeCard: View {
    @Environment(AppModel.self) private var app
    let now: Date

    var body: some View {
        let events = app.upcomingEvents(hours: 4, now: now)
        let active = app.transit.routes.compactMap { route -> (TransitRoute, TransitQuery)? in
            guard route.timing != .now, let query = TransitPlanner.query(for: route, events: events, now: now),
                  query.time.timeIntervalSince(now) < 3 * 3600 else { return nil }
            return (route, query)
        }
        if let first = active.first {
            let route = first.0
            let query = first.1
            let state = app.transit.state(for: route)
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                SectionHeader("Your ride", actionTitle: "Travel") { app.pendingDeepLink = .module(.travel) }
                StandardCard(padding: StandardSpacing.s) {
                    VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                        Text(route.triggerText(query)).font(StandardFont.caption).foregroundStyle(StandardColor.accent)
                        Text("\(route.from.name) → \(route.to.name)").font(StandardFont.callout)
                        if let error = state.error {
                            Text(error).font(StandardFont.caption).foregroundStyle(StandardColor.warning)
                        } else if state.connections.isEmpty {
                            Text(state.isLoading ? "Looking up connections…" : "No connections yet.")
                                .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                        }
                        ForEach(state.connections.filter { $0.departure.best > now.addingTimeInterval(-30) }.prefix(2)) { connection in
                            TransitConnectionRow(connection: connection, now: now, walkMinutes: route.timing == .afterEvent ? 0 : route.walkMinutes)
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
