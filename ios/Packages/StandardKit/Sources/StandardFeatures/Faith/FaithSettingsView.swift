import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Settings → Faith: choose a faith (or none, or not to say), prayer times and reminders,
/// the morning prayer and an intention. Everything stays on this device.
struct FaithSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var editing: PrayerSlot?
    @State private var adding = false
    @State private var askNotifications = false

    var body: some View {
        @Bindable var preferences = app.preferences
        let faith = preferences.faith
        List {
            Section {
                Picker("Faith", selection: Binding(get: { faith.faith }, set: { preferences.faith.choose($0) })) {
                    ForEach(Faith.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("faith.picker")
            } footer: {
                Text("Optional and private: this stays on this device. It is not synced, not sent to STANDARD's servers and not shared with Claude.")
                    .sectionText()
            }

            if faith.isActive {
                Section {
                    Toggle("Remind me", isOn: Binding(get: { faith.remindersOn }, set: { on in
                        preferences.faith.remindersOn = on
                        if on { Task { _ = await app.reminders.requestAuthorization() } }
                    }))
                    .accessibilityIdentifier("faith.reminders")
                    ForEach(faith.slots) { slot in
                        slotRow(slot, preferences: preferences)
                    }
                    .onDelete { offsets in preferences.faith.slots.remove(atOffsets: offsets) }
                    Button { adding = true } label: { Label("Add a time", systemImage: "plus") }
                    Button("Use the suggested times again") { preferences.faith.slots = faith.faith.presetSlots }
                        .foregroundStyle(StandardColor.textSecondary)
                } header: { Text("\(faith.faith.practiceWord) times").sectionText() } footer: {
                    Text("Times tied to the sun move every day; they are worked out on this device.").sectionText()
                }

                Section {
                    NavigationLink {
                        FaithPlaceView()
                    } label: {
                        LabeledContent("Place", value: app.prayerPlace?.name ?? "Not set")
                    }
                    if faith.missingPlace(fallback: preferences.weatherPlace) {
                        Text("Pick a place so times tied to sunrise and sunset can be worked out.")
                            .font(StandardFont.caption).foregroundStyle(StandardColor.warning)
                    }
                    if faith.faith == .muslim {
                        Picker("Calculation", selection: $preferences.faith.method) {
                            ForEach(PrayerCalculationMethod.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        Toggle("Later Asr (Hanafi)", isOn: $preferences.faith.hanafiAfternoon)
                    }
                } header: { Text("Sun times").sectionText() }

                Section {
                    Toggle("\(faith.faith.practiceWord) in the morning plan", isOn: $preferences.faith.morningPrayer)
                        .accessibilityIdentifier("faith.morning")
                    TextField("Intention or verse (optional)", text: $preferences.faith.intention, axis: .vertical)
                        .lineLimit(1...4)
                } header: { Text("Morning").sectionText() } footer: {
                    Text("The day planner starts with a moment for \(faith.faith.practiceWord.lowercased()), your intention and today's times.")
                        .sectionText()
                }

                Section {
                    LabeledContent("Days in a row", value: "\(faith.streak(today: Date()))")
                    NavigationLink("Today's times") { PrayerTodayView() }
                }
            }
        }
        .navigationTitle("Faith")
        .sheet(item: $editing) { slot in
            NavigationStack {
                PrayerSlotEditor(slot: slot) { updated in
                    if let index = preferences.faith.slots.firstIndex(where: { $0.id == updated.id }) {
                        preferences.faith.slots[index] = updated
                    }
                }
            }
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                PrayerSlotEditor(slot: PrayerSlot(name: "", rule: .fixed(minutes: 12 * 60))) { preferences.faith.slots.append($0) }
            }
        }
    }

    private func slotRow(_ slot: PrayerSlot, preferences: PreferencesStore) -> some View {
        let time = app.preferences.faith.schedule(on: slotDay(slot), place: app.prayerPlace)
            .first { $0.slot.id == slot.id }?.time
        return HStack {
            Button { editing = slot } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(slot.name).foregroundStyle(StandardColor.textPrimary)
                    Text([PrayerSlotEditor.weekdayText(slot.weekday), slot.ruleText].compactMap { $0 }.joined(separator: " · "))
                        .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                }
            }
            .buttonStyle(.plain)
            Spacer()
            if let time, slot.isOn {
                Text(time.formatted(date: .omitted, time: .shortened))
                    .font(StandardFont.callout.monospacedDigit()).foregroundStyle(StandardColor.textSecondary)
            }
            Toggle(slot.name, isOn: Binding(get: { slot.isOn }, set: { on in
                if let index = preferences.faith.slots.firstIndex(where: { $0.id == slot.id }) { preferences.faith.slots[index].isOn = on }
            }))
            .labelsHidden()
        }
    }

    /// The next day the slot happens (today for daily ones), so its time can be shown.
    private func slotDay(_ slot: PrayerSlot) -> Date {
        let calendar = Calendar.current
        guard let weekday = slot.weekday else { return Date() }
        let today = calendar.startOfDay(for: Date())
        for offset in 0..<7 {
            let day = calendar.date(byAdding: .day, value: offset, to: today)!
            if calendar.component(.weekday, from: day) == weekday { return day.addingTimeInterval(12 * 3600) }
        }
        return Date()
    }
}

/// Edits one prayer time: a fixed clock time or one tied to the sun, every day or one weekday.
struct PrayerSlotEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var slot: PrayerSlot
    @State private var tiedToSun: Bool
    @State private var time: Date
    @State private var event: SolarEvent
    @State private var offset: Int
    let onSave: (PrayerSlot) -> Void

    init(slot: PrayerSlot, onSave: @escaping (PrayerSlot) -> Void) {
        _slot = State(initialValue: slot)
        self.onSave = onSave
        switch slot.rule {
        case .fixed(let minutes):
            _tiedToSun = State(initialValue: false)
            _time = State(initialValue: Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(minutes) * 60))
            _event = State(initialValue: .sunrise)
            _offset = State(initialValue: 0)
        case .solar(let event, let offset):
            _tiedToSun = State(initialValue: true)
            _time = State(initialValue: Calendar.current.startOfDay(for: Date()).addingTimeInterval(7 * 3600))
            _event = State(initialValue: event)
            _offset = State(initialValue: offset)
        }
    }

    static func weekdayText(_ weekday: Int?) -> String? {
        guard let weekday, (1...7).contains(weekday) else { return nil }
        return Calendar.current.weekdaySymbols[weekday - 1]
    }

    var body: some View {
        Form {
            TextField("Name", text: $slot.name)
                .accessibilityIdentifier("prayerSlot.name")
            Picker("Repeats", selection: $slot.weekday) {
                Text("Every day").tag(Int?.none)
                ForEach(1...7, id: \.self) { day in Text(Self.weekdayText(day) ?? "").tag(Int?.some(day)) }
            }
            Toggle("Tied to the sun", isOn: $tiedToSun)
            if tiedToSun {
                Picker("Moment", selection: $event) {
                    ForEach(SolarEvent.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Stepper(value: $offset, in: -180...180, step: 5) {
                    Text(offset == 0 ? "Exactly then" : offset > 0 ? "\(offset) min after" : "\(-offset) min before")
                }
            } else {
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
            }
        }
        .navigationTitle(slot.name.isEmpty ? "New time" : slot.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    var result = slot
                    result.name = slot.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if tiedToSun {
                        result.rule = .solar(event, offsetMinutes: offset)
                    } else {
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
                        result.rule = .fixed(minutes: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
                    }
                    onSave(result)
                    dismiss()
                }
                .disabled(slot.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }
}

/// Where prayer times are worked out for. Only the typed name is sent to the place search.
struct FaithPlaceView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var searching = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                if let place = app.preferences.faith.place {
                    LabeledContent(place.name, value: place.detail ?? "")
                    Button("Use the weather place instead") { app.preferences.faith.place = nil }
                } else if let place = app.preferences.weatherPlace {
                    LabeledContent(place.name, value: "Weather place")
                } else {
                    Text("No place yet.").foregroundStyle(StandardColor.textSecondary)
                }
            } header: { Text("Current place").sectionText() }
            Section {
                if searching { ProgressView() }
                ForEach(results) { place in
                    Button {
                        app.preferences.faith.place = place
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
                Text("Only the name you type is sent to Open-Meteo's place search. Your faith is not.").sectionText()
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
        .navigationTitle("Place")
        .errorAlert($error)
    }
}
