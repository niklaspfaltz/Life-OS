import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Create or change a saved trip: two stops, and when it matters.
struct RouteEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let route: TransitRoute?

    @State private var name = ""
    @State private var from: TransitStop?
    @State private var to: TransitStop?
    @State private var timing: TransitRoute.Timing = .afterEvent
    @State private var keyword = ""
    @State private var walkMinutes = 5
    @State private var picking: Field?
    @State private var loaded = false

    enum Field: String, Identifiable { case from, to; var id: String { rawValue } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. Home after football", text: $name)
                        .accessibilityIdentifier("route.name")
                }
                Section {
                    stopRow("From", stop: from) { picking = .from }
                    stopRow("To", stop: to) { picking = .to }
                    if from != nil || to != nil {
                        Button("Swap", systemImage: "arrow.up.arrow.down") {
                            let first = from
                            from = to
                            to = first
                        }
                    }
                } header: { Text("Stops").sectionText() }

                Section {
                    Picker("When", selection: $timing) {
                        Text("After a calendar entry").tag(TransitRoute.Timing.afterEvent)
                        Text("Before a calendar entry").tag(TransitRoute.Timing.beforeEvent)
                        Text("Any time (next departures)").tag(TransitRoute.Timing.now)
                    }
                    if timing != .now {
                        TextField("Entry title contains, e.g. Fussball", text: $keyword)
                            .textInputAutocapitalization(.never)
                            .accessibilityIdentifier("route.keyword")
                        let titles = suggestions
                        if !titles.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(titles, id: \.self) { title in
                                        Button(title) { keyword = title }.buttonStyle(.bordered).tint(StandardColor.accent)
                                    }
                                }
                            }
                        }
                        Stepper(timing == .beforeEvent ? "Walk from the stop: \(walkMinutes) min" : "Walk to the stop: \(walkMinutes) min", value: $walkMinutes, in: 0...45)
                    }
                } header: { Text("When").sectionText() } footer: {
                    Text(footer).sectionText()
                }
            }
            .navigationTitle(route == nil ? "New trip" : "Edit trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!canSave) }
            }
            .sheet(item: $picking) { field in
                StopSearchView(title: field == .from ? "From" : "To") { stop in
                    if field == .from { from = stop } else { to = stop }
                    let destination: TransitStop? = field == .to ? stop : to
                    if name.isEmpty, let destination { name = "To \(destination.name)" }
                }
            }
            .onAppear(perform: load)
        }
    }

    private func stopRow(_ title: String, stop: TransitStop?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            LabeledContent(title) {
                Text(stop?.name ?? "Choose a stop").foregroundStyle(stop == nil ? StandardColor.textTertiary : StandardColor.textPrimary)
            }
        }
        .foregroundStyle(StandardColor.textPrimary)
    }

    /// Titles of the next week's entries, to tap instead of typing.
    private var suggestions: [String] {
        var seen = Set<String>()
        return app.upcomingEvents(hours: 7 * 24).filter { !$0.isAllDay }.map(\.title)
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .prefix(8).map { $0 }
    }

    private var footer: String {
        switch timing {
        case .afterEvent: "When a matching entry ends, the trip shows the next departures, on Home too. Walking time is added after the end."
        case .beforeEvent: "Shows connections that get you there in time, with walking time before the start."
        case .now: "Shows the next departures whenever you open Travel."
        }
    }

    private var canSave: Bool {
        guard let from, let to, from.id != to.id, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return timing == .now || !keyword.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let route else { return }
        name = route.name
        from = route.from
        to = route.to
        timing = route.timing
        keyword = route.eventKeyword
        walkMinutes = route.walkMinutes
    }

    private func save() {
        guard let from, let to else { return }
        app.transit.save(TransitRoute(id: route?.id ?? UUID(), name: name.trimmingCharacters(in: .whitespaces), from: from, to: to,
                                      timing: timing, eventKeyword: keyword.trimmingCharacters(in: .whitespaces), walkMinutes: walkMinutes))
        dismiss()
    }
}

/// Search Swiss stops by name.
struct StopSearchView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let title: String
    var onPick: (TransitStop) -> Void

    @State private var query = ""
    @State private var results: [TransitStop] = []
    @State private var searching = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                if searching { ProgressView() }
                if let message { Text(message).foregroundStyle(StandardColor.textSecondary) }
                ForEach(results) { stop in
                    Button {
                        onPick(stop)
                        dismiss()
                    } label: {
                        Label(stop.name, systemImage: "mappin.circle").foregroundStyle(StandardColor.textPrimary)
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Stop or station")
            .task(id: query) {
                guard query.trimmingCharacters(in: .whitespaces).count >= 2 else { results = []; message = nil; return }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                searching = true
                defer { searching = false }
                do {
                    results = try await app.transit.searchStops(query)
                    message = results.isEmpty ? "No stops found. Try the town and stop, e.g. “Zürich, Bellevue”." : nil
                } catch {
                    guard !Task.isCancelled else { return }
                    message = (error as? LocalizedError)?.errorDescription ?? "The search did not work. Check the connection."
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
