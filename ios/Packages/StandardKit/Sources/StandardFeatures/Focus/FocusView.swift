import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Focus timer and pomodoro. The running state lives in the App Group, so the widget and the
/// Live Activity show the same countdown even when the app is closed.
struct FocusView: View {
    @Environment(AppModel.self) private var app
    @State private var label = ""
    @State private var taskID: UUID?
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        ScrollView {
            VStack(spacing: StandardSpacing.xl) {
                if let state = app.focus.state, app.focus.isActive {
                    running(state)
                } else {
                    setup
                }
                if let finished = app.focus.lastFinished {
                    StandardCard {
                        HStack {
                            Image(systemName: "checkmark.seal").foregroundStyle(StandardColor.positive)
                            Text("Session saved: \(DurationText.hoursMinutes(finished.focusedSeconds)) focused.")
                            Spacer()
                            Button("OK") { app.focus.dismissSummary() }
                        }
                    }
                }
                history
            }
            .padding(.horizontal, StandardSpacing.screenMargin)
            .padding(.vertical, StandardSpacing.l)
        }
        .standardScreen()
        .navigationTitle("Focus")
        .errorAlert($error)
    }

    private func running(_ state: FocusTimerState) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: StandardSpacing.l) {
                Text(state.phase == .focus ? (state.label ?? "Focus") : (state.phase == .longBreak ? "Long break" : "Short break"))
                    .font(StandardFont.headline).foregroundStyle(StandardColor.textSecondary)
                ZStack {
                    ProgressRing(progress: state.phaseProgress(now: context.date), lineWidth: 4,
                                 tint: state.phase == .focus ? StandardColor.accent : StandardColor.positive)
                    VStack(spacing: 4) {
                        FocusClock(text: DurationText.clock(state.remaining(now: context.date)))
                        if state.configuration.mode == .pomodoro {
                            Text("Round \(state.cycle) of \(state.configuration.totalCycles)").font(StandardFont.footnote)
                                .foregroundStyle(StandardColor.textSecondary)
                        }
                        if state.status == .paused { Text("Paused").font(StandardFont.footnote).foregroundStyle(StandardColor.warning) }
                    }
                }
                .frame(width: 260, height: 260)
                .accessibilityElement(children: .combine)
                HStack(spacing: StandardSpacing.m) {
                    Button(state.status == .paused ? "Resume" : "Pause") {
                        if state.status == .paused { app.focus.resume() } else { app.focus.pause() }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    if state.configuration.mode == .pomodoro {
                        Button("Skip") { app.focus.skipPhase() }.buttonStyle(SecondaryButtonStyle())
                    }
                    Button("End") { app.focus.stop() }.buttonStyle(SecondaryButtonStyle())
                }
                Text("Focused so far: \(DurationText.hoursMinutes(state.focusedSeconds(now: context.date)))")
                    .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var setup: some View {
        @Bindable var preferences = app.preferences
        VStack(spacing: StandardSpacing.l) {
            SegmentedPicker("Mode", selection: $preferences.focus.mode, options: [(.timer, "Timer"), (.pomodoro, "Pomodoro")])
            // Text styles only: the largest-text audit flagged this line while the number had a
            // point size (run 50282225569).
            Text("\(preferences.focus.focusMinutes)").font(StandardFont.metricDisplay) + Text(" min").font(StandardFont.headline).foregroundStyle(StandardColor.textSecondary)
            // Wraps to a second row at large text sizes instead of squeezing the numbers.
            FlowLayout(spacing: StandardSpacing.s) {
                ForEach([15, 25, 45, 60, 90], id: \.self) { minutes in
                    FilterChip("\(minutes)", selected: preferences.focus.focusMinutes == minutes) {
                        preferences.focus.focusMinutes = minutes
                    }
                    .accessibilityLabel("\(minutes) minutes")
                }
            }
            StandardCard {
                VStack(spacing: StandardSpacing.s) {
                    Stepper("Focus: \(preferences.focus.focusMinutes) min", value: $preferences.focus.focusMinutes, in: 1...240)
                    if preferences.focus.mode == .pomodoro {
                        Stepper("Short break: \(preferences.focus.shortBreakMinutes) min", value: $preferences.focus.shortBreakMinutes, in: 1...30)
                        Stepper("Long break: \(preferences.focus.longBreakMinutes) min", value: $preferences.focus.longBreakMinutes, in: 1...60)
                        Stepper("Rounds: \(preferences.focus.totalCycles)", value: $preferences.focus.totalCycles, in: 1...12)
                        Stepper("Long break every \(preferences.focus.cyclesBeforeLongBreak)", value: $preferences.focus.cyclesBeforeLongBreak, in: 1...8)
                    }
                    TextField("What are you focusing on? (optional)", text: $label, axis: .vertical)
                    Picker("Task", selection: $taskID) {
                        Text("No task").tag(UUID?.none)
                        ForEach(app.store.tasks.tasks(matching: TaskQuery(view: .today))) { Text($0.title).tag(UUID?.some($0.id)) }
                    }
                }
            }
            Button("Start focus") {
                let task = taskID.flatMap { app.store.tasks.task(id: $0) }
                let title = label.isEmpty ? task?.title : label
                app.focus.start(configuration: preferences.focus, label: title, category: task?.list?.name, taskID: taskID)
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }

    private var history: some View {
        let calendar = app.store.tasks.calendar
        let week = DayMath.weekInterval(containing: Date(), calendar: calendar)
        let sessions = app.store.focus.sessions(in: week).sorted { $0.startedAt > $1.startedAt }
        let total = sessions.reduce(0) { $0 + $1.focusedSeconds }
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("This week · \(DurationText.hoursMinutes(total))")
            if sessions.isEmpty {
                Text("No focus sessions yet this week.").font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
            }
            ForEach(sessions.prefix(10)) { session in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.label ?? "Focus").font(StandardFont.callout)
                        Text(session.startedAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())).font(StandardFont.caption)
                            .foregroundStyle(StandardColor.textSecondary)
                    }
                    Spacer()
                    Text(DurationText.hoursMinutes(session.focusedSeconds)).font(StandardFont.footnote.monospacedDigit())
                }
                .padding(.vertical, 4)
                Divider()
            }
        }
    }
}

/// The running countdown inside the ring: numerals with a point size that follows Dynamic Type
/// (`@ScaledMetric`) and shrinks to fit the ring. A view of its own, so the scaled size belongs to
/// the running timer only and the setup screen uses text styles alone.
private struct FocusClock: View {
    let text: String
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 64

    var body: some View {
        Text(text).font(StandardFont.metricLarge(size: size))
            .lineLimit(1).minimumScaleFactor(0.5)
    }
}
