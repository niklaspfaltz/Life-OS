import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Long press on a calendar entry: "Doesn't concern me". The entry stays in the calendar; the
/// planner, Home, widgets and Claude treat its time as free. Only external entries (Apple
/// Calendar, subscriptions): STANDARD's own events can simply be deleted.
struct EventRelevanceMenu: ViewModifier {
    @Environment(AppModel.self) private var app
    let event: AgendaEvent?

    func body(content: Content) -> some View {
        if let event, event.source == .apple {
            content.contextMenu {
                Button("Doesn't concern me", systemImage: "person.crop.circle.badge.xmark") {
                    app.dismissEvent(event)
                }
                if event.seriesID != nil {
                    Button("No repeat concerns me", systemImage: "repeat") {
                        app.dismissEvent(event, wholeSeries: true)
                    }
                }
            }
        } else {
            content
        }
    }
}

extension View {
    func eventRelevanceMenu(_ event: AgendaEvent?) -> some View { modifier(EventRelevanceMenu(event: event)) }
}

/// The day's entries the user dismissed, folded into one line that opens to bring them back.
struct DismissedEventsStrip: View {
    @Environment(AppModel.self) private var app
    let events: [AgendaEvent]
    @State private var expanded = false

    var body: some View {
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: StandardSpacing.xxs) {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    HStack {
                        Image(systemName: "eye.slash").accessibilityHidden(true)
                        Text(events.count == 1 ? "1 entry doesn't concern you" : "\(events.count) entries don't concern you")
                        Spacer()
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").accessibilityHidden(true)
                    }
                    .font(StandardFont.caption)
                    .foregroundStyle(StandardColor.textSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(expanded ? "Hides the list" : "Shows them so you can bring one back")
                if expanded {
                    ForEach(events) { event in
                        HStack {
                            AgendaRow(event: event).opacity(0.6)
                            Button("Show again") { app.restoreEvent(event) }
                                .font(StandardFont.caption)
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
    }
}

/// Settings → Calendars → Entries that don't concern you: repeating series and single
/// entries the user dismissed, with a way to bring everything back.
struct DismissedEventsSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var upcoming: [AgendaEvent] = []
    @State private var confirmReset = false

    var body: some View {
        let dismissals = app.preferences.eventDismissals
        Form {
            Section {
                if upcoming.isEmpty {
                    Text("Nothing in the next eight weeks.").foregroundStyle(StandardColor.textSecondary)
                } else {
                    ForEach(upcoming) { event in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.title).font(StandardFont.callout)
                            Text(event.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                                 + (dismissals.dismissesSeries(of: event) ? " · whole series" : ""))
                                .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                        }
                        .swipeActions {
                            Button("Show again") {
                                app.restoreEvent(event)
                                load()
                            }
                            .tint(StandardColor.accent)
                        }
                    }
                }
            } header: {
                Text("Coming up")
            } footer: {
                Text("Long-press an entry in the planner or on Home and choose \u{201C}Doesn't concern me\u{201D}. It stays in your calendar, but STANDARD and Claude treat the time as free. Swipe to bring one back.")
                    .sectionText()
            }
            if !dismissals.isEmpty {
                Section {
                    Button("Show all entries again", role: .destructive) { confirmReset = true }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Not for me")
        .task { load() }
        .confirmationDialog("Show every dismissed entry again?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Show all again", role: .destructive) {
                app.preferences.eventDismissals = EventDismissals()
                load()
            }
        }
    }

    private func load() {
        let now = Date()
        var seenSeries = Set<String>()
        upcoming = app.dismissedEvents(in: DateInterval(start: now.addingTimeInterval(-86_400), duration: 57 * 86_400)).filter { event in
            // One line per dismissed series.
            guard let series = event.seriesID, app.preferences.eventDismissals.dismissesSeries(of: event) else { return true }
            return seenSeries.insert(series).inserted
        }
    }
}
