import SwiftUI
import UIKit
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Turns one method on or off and sets it up.
struct ScreenTimeMethodView: View {
    @Environment(AppModel.self) private var app
    let method: ScreenTimeMethod
    @State private var editingWindow: PhoneFreeWindow?
    @State private var addingWindow = false
    @State private var addingApp = false

    var body: some View {
        @Bindable var preferences = app.preferences
        let settings = preferences.screenTime
        Form {
            Section {
                Toggle(method.title, isOn: Binding(get: { settings.uses(method) }, set: { on in
                    if on { preferences.screenTime.methods.insert(method) } else { preferences.screenTime.methods.remove(method) }
                    if on, method != .mindfulPause { Task { _ = await app.reminders.requestAuthorization() } }
                }))
                .accessibilityIdentifier("screenTime.toggle")
            } footer: { Text(method.detail).sectionText() }

            switch method {
            case .dailyLimit:
                Section {
                    Stepper(value: $preferences.screenTime.dailyGoalMinutes, in: 15...(12 * 60), step: 15) {
                        LabeledContent("Daily goal", value: ScreenTimeSettings.duration(settings.dailyGoalMinutes))
                    }
                    MinutesTimePicker(title: "Ask for today's total at", minutes: $preferences.screenTime.logReminderMinutes)
                } footer: {
                    Text("The reminder is skipped once the day is logged.").sectionText()
                }
            case .mindfulPause:
                mindfulPauseSections(settings: settings, preferences: preferences)
            case .phoneFree:
                Section {
                    ForEach(settings.windows) { window in
                        Button { editingWindow = window } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(window.name).foregroundStyle(StandardColor.textPrimary)
                                Text("\(ScreenTimeSettings.clock(window.startMinutes))–\(ScreenTimeSettings.clock(window.endMinutes)) · \(Self.days(window.weekdays))")
                                    .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                            }
                        }
                    }
                    .onDelete { preferences.screenTime.windows.remove(atOffsets: $0) }
                    Button { addingWindow = true } label: { Label("Add a phone-free time", systemImage: "plus") }
                } footer: {
                    Text("A reminder comes when each one starts. With Focus, iOS can also silence apps then: Settings → Focus.").sectionText()
                }
            case .bedtime:
                Section {
                    MinutesTimePicker(title: "Screens off at", minutes: $preferences.screenTime.bedtimeMinutes)
                } footer: {
                    Text("For a hard stop, set Downtime in Settings → Screen Time to the same time.").sectionText()
                }
            case .weeklyCheckIn:
                Section {
                    Picker("Day", selection: $preferences.screenTime.checkInWeekday) {
                        ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                    }
                    MinutesTimePicker(title: "Time", minutes: $preferences.screenTime.checkInMinutes)
                }
            }
        }
        .navigationTitle(method.title)
        .sheet(item: $editingWindow) { window in
            PhoneFreeWindowEditor(window: window) { updated in
                if let i = preferences.screenTime.windows.firstIndex(where: { $0.id == updated.id }) { preferences.screenTime.windows[i] = updated }
            }
        }
        .sheet(isPresented: $addingWindow) {
            PhoneFreeWindowEditor(window: PhoneFreeWindow(name: "", startMinutes: 20 * 60, endMinutes: 21 * 60)) {
                preferences.screenTime.windows.append($0)
            }
        }
        .sheet(isPresented: $addingApp) { PausedAppPicker() }
    }

    @ViewBuilder
    private func mindfulPauseSections(settings: ScreenTimeSettings, preferences: PreferencesStore) -> some View {
        @Bindable var preferences = preferences
        Section {
            ForEach(settings.pausedApps) { paused in
                LabeledContent(paused.name, value: paused.urlScheme == nil ? "No reopen link" : "")
            }
            .onDelete { preferences.screenTime.pausedApps.remove(atOffsets: $0) }
            Button { addingApp = true } label: { Label("Add an app", systemImage: "plus") }
                .accessibilityIdentifier("screenTime.addApp")
        } header: { Text("Apps").sectionText() }

        Section {
            Stepper(value: $preferences.screenTime.pauseSeconds, in: 3...30) {
                LabeledContent("Breathe for", value: "\(settings.pauseSeconds) s")
            }
            Stepper(value: $preferences.screenTime.graceMinutes, in: 1...60) {
                LabeledContent("No new pause for", value: "\(settings.graceMinutes) min")
            }
        } footer: {
            Text("After you choose to continue, the same app opens without a pause for this long.").sectionText()
        }

        Section {
            VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                ForEach(Array(Self.setupSteps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: StandardSpacing.xs) {
                        Text("\(index + 1).").font(StandardFont.callout.monospacedDigit()).foregroundStyle(StandardColor.textSecondary)
                        Text(step).font(StandardFont.callout)
                    }
                }
            }
            .padding(.vertical, StandardSpacing.xxs)
            Button("Open Shortcuts") {
                if let url = URL(string: "shortcuts://") { UIApplication.shared.open(url) }
            }
        } header: { Text("Set up once per app").sectionText() } footer: {
            Text("iOS only lets Shortcuts react to an app opening, so this one automation is needed. STANDARD never sees which apps you use beyond the ones you add here.")
                .sectionText()
        }
    }

    static let setupSteps = [
        "In Shortcuts, open Automation and tap +.",
        "Choose App, pick the app (e.g. Instagram) and “Is Opened”. Choose “Run Immediately”.",
        "Add the action “Mindful Pause” from STANDARD and type the app's name as above.",
        "Done. Next time the app opens, STANDARD shows a short pause first.",
    ]

    static func days(_ weekdays: Set<Int>) -> String {
        guard !weekdays.isEmpty, weekdays.count < 7 else { return "Every day" }
        if weekdays == [2, 3, 4, 5, 6] { return "Weekdays" }
        if weekdays == [1, 7] { return "Weekends" }
        return weekdays.sorted().map { Calendar.current.shortWeekdaySymbols[$0 - 1] }.joined(separator: ", ")
    }
}

/// Add an app to the mindful pause: a suggestion or any name with an optional URL scheme.
struct PausedAppPicker: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var scheme = ""

    var body: some View {
        let existing = Set(app.preferences.screenTime.pausedApps.map(\.id))
        NavigationStack {
            Form {
                Section {
                    ForEach(PausedApp.suggestions.filter { !existing.contains($0.id) }) { suggestion in
                        Button(suggestion.name) { add(suggestion) }
                    }
                } header: { Text("Suggestions").sectionText() }
                Section {
                    TextField("App name", text: $name)
                    TextField("Link to open it (optional, e.g. spotify://)", text: $scheme)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    Button("Add") {
                        let trimmed = scheme.trimmingCharacters(in: .whitespaces)
                        add(PausedApp(name: name.trimmingCharacters(in: .whitespaces),
                                      urlScheme: trimmed.isEmpty ? nil : (trimmed.contains("://") ? trimmed : trimmed + "://")))
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || existing.contains(name.trimmingCharacters(in: .whitespaces).lowercased()))
                } header: { Text("Another app").sectionText() } footer: {
                    Text("Without a link, “Continue” asks you to switch back to the app yourself.").sectionText()
                }
            }
            .navigationTitle("Add an app")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func add(_ pausedApp: PausedApp) {
        app.preferences.screenTime.pausedApps.append(pausedApp)
        dismiss()
    }
}

struct PhoneFreeWindowEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var window: PhoneFreeWindow
    let onSave: (PhoneFreeWindow) -> Void

    init(window: PhoneFreeWindow, onSave: @escaping (PhoneFreeWindow) -> Void) {
        _window = State(initialValue: window)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (e.g. Homework)", text: $window.name)
                MinutesTimePicker(title: "From", minutes: $window.startMinutes)
                MinutesTimePicker(title: "Until", minutes: $window.endMinutes)
                Section {
                    ForEach(1...7, id: \.self) { day in
                        Toggle(Calendar.current.weekdaySymbols[day - 1], isOn: Binding(
                            get: { window.weekdays.isEmpty || window.weekdays.contains(day) },
                            set: { on in
                                var days = window.weekdays.isEmpty ? Set(1...7) : window.weekdays
                                if on { days.insert(day) } else { days.remove(day) }
                                window.weekdays = days.count == 7 ? [] : days
                            }))
                    }
                } header: { Text("Days").sectionText() }
            }
            .navigationTitle(window.name.isEmpty ? "Phone-free time" : window.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        window.name = window.name.trimmingCharacters(in: .whitespaces)
                        onSave(window)
                        dismiss()
                    }
                    .disabled(window.name.trimmingCharacters(in: .whitespaces).isEmpty || window.startMinutes == window.endMinutes)
                }
            }
        }
    }
}

/// The pause before an app: breathe, then decide.
struct MindfulPauseView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var countdownSize: CGFloat = 44
    let appName: String
    @State private var remaining = 10
    @State private var inhale = false
    @State private var decided = false
    @State private var switchBack = false

    var body: some View {
        let settings = app.preferences.screenTime
        let calendar = app.store.tasks.calendar
        let now = Date()
        let tally = settings.pauseTally(on: now, calendar: calendar)
        VStack(spacing: StandardSpacing.l) {
            Spacer()
            Circle()
                .fill(StandardColor.accent.opacity(0.18))
                .overlay(Circle().stroke(StandardColor.accent, lineWidth: 2))
                .frame(width: 180, height: 180)
                .scaleEffect(reduceMotion ? 1 : (inhale ? 1 : 0.6))
                .animation(reduceMotion ? nil : .easeInOut(duration: 4).repeatForever(autoreverses: true), value: inhale)
                .overlay(Text(remaining > 0 ? "\(remaining)" : "").font(.system(size: countdownSize, weight: .semibold, design: .rounded)).monospacedDigit())
                .accessibilityLabel(remaining > 0 ? "Breathe. \(remaining) seconds" : "Pause over")
            Text(remaining > 0 ? "Breathe in, breathe out." : "Do you still want to open \(appName)?")
                .font(StandardFont.title).multilineTextAlignment(.center)
            if let window = settings.activeWindow(at: now, calendar: calendar) {
                Text("It's phone-free time: \(window.name) until \(ScreenTimeSettings.clock(window.endMinutes)).")
                    .font(StandardFont.callout).foregroundStyle(StandardColor.warning).multilineTextAlignment(.center)
            }
            Text(tally.total == 0 ? "First pause today." : "Pauses today: \(tally.total). You stopped \(tally.stopped) times.")
                .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
            if switchBack {
                Text("Switch back to \(appName) yourself. No pause for the next \(settings.graceMinutes) min.")
                    .font(StandardFont.callout).multilineTextAlignment(.center)
            }
            Spacer()
            VStack(spacing: StandardSpacing.s) {
                Button("I'll leave it") { decide(continued: false) }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("pause.stop")
                Button("Continue to \(appName)") { decide(continued: true) }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("pause.continue")
            }
            .disabled(remaining > 0 || decided)
            .opacity(remaining > 0 ? 0.4 : 1)
        }
        .padding(StandardSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .standardScreen()
        .interactiveDismissDisabled(remaining > 0)
        .task {
            // Right after "Continue" (or with the pause turned off) there is nothing to wait for.
            guard settings.shouldPause(appName, now: Date()) else {
                remaining = 0
                decided = true
                switchBack = true
                return
            }
            remaining = settings.pauseSeconds
            inhale = true
            while remaining > 0, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                remaining -= 1
            }
        }
    }

    private func decide(continued: Bool) {
        decided = true
        app.recordPause(appName: appName, continued: continued)
        guard continued else { dismiss(); return }
        if let scheme = app.preferences.screenTime.pausedApp(named: appName)?.urlScheme, let url = URL(string: scheme) {
            dismiss()
            UIApplication.shared.open(url)
        } else {
            switchBack = true
        }
    }
}
