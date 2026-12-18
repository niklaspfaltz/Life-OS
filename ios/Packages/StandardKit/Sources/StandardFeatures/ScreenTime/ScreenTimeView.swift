import Charts
import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Screen time: the daily total the user logs from iOS Screen Time, the trend against the goal,
/// and the methods they chose to keep it in check.
struct ScreenTimeView: View {
    @Environment(AppModel.self) private var app
    @State private var logging = false

    var body: some View {
        @Bindable var preferences = app.preferences
        let settings = preferences.screenTime
        let calendar = app.store.tasks.calendar
        let now = Date()
        let week = settings.week(endingOn: now, calendar: calendar)
        List {
            if let window = settings.activeWindow(at: now, calendar: calendar) {
                Section {
                    Label("Phone-free now: \(window.name) until \(ScreenTimeSettings.clock(window.endMinutes))", systemImage: "iphone.slash")
                        .foregroundStyle(StandardColor.accent)
                }
            }

            Section {
                todayRow(settings: settings, now: now, calendar: calendar)
                Chart {
                    ForEach(week, id: \.day) { item in
                        BarMark(x: .value("Day", item.day, unit: .day), y: .value("Minutes", item.minutes ?? 0))
                            .foregroundStyle((item.minutes ?? 0) > settings.dailyGoalMinutes ? StandardColor.warning : StandardColor.accent)
                    }
                    if settings.uses(.dailyLimit) {
                        RuleMark(y: .value("Goal", settings.dailyGoalMinutes))
                            .foregroundStyle(StandardColor.textSecondary)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.narrow)) } }
                .chartYAxis { AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel { if let m = value.as(Int.self) { Text("\(m / 60) h") } }
                } }
                .frame(height: 140)
                .accessibilityLabel("Screen time over the last seven days")
                Button { logging = true } label: { Label("Log screen time", systemImage: "square.and.pencil") }
                    .accessibilityIdentifier("screenTime.log")
            } header: { Text("This week").sectionText() } footer: {
                Text("iOS does not let apps read Screen Time, so you copy the total from Settings → Screen Time. It takes five seconds.")
                    .sectionText()
            }

            Section {
                StatRow {
                    StatTile("Average", value: settings.average(weekEndingOn: now, calendar: calendar).map(ScreenTimeSettings.duration) ?? "–")
                    StatTile("Vs last week", value: settings.trend(weekEndingOn: now, calendar: calendar).map(Self.percent) ?? "–")
                    StatTile("Within goal", value: "\(settings.streakWithinGoal(today: now, calendar: calendar)) d")
                }
                if settings.uses(.mindfulPause) {
                    let tally = settings.pauseTally(on: now, calendar: calendar)
                    LabeledContent("Pauses today", value: "\(tally.total) · \(tally.stopped) times you stopped")
                }
            }

            Section {
                ForEach(ScreenTimeMethod.allCases) { method in
                    NavigationLink {
                        ScreenTimeMethodView(method: method)
                    } label: {
                        HStack(spacing: StandardSpacing.s) {
                            Image(systemName: method.symbol).frame(width: 26).foregroundStyle(StandardColor.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(method.title)
                                Text(method.detail).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                            }
                            Spacer(minLength: 0)
                            if settings.uses(method) {
                                Text("On").font(StandardFont.caption.weight(.semibold)).foregroundStyle(StandardColor.positive)
                            }
                        }
                    }
                    .accessibilityIdentifier("screenTime.method.\(method.rawValue)")
                }
            } header: { Text("Methods").sectionText() } footer: {
                Text("Pick any you like. Hard app limits and blocking need Apple's Family Controls permission, which a self-installed app does not get; for those use Settings → Screen Time → App Limits and Downtime.")
                    .sectionText()
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .navigationTitle("Screen time")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { AddButton(label: "Log screen time") { logging = true } } }
        .sheet(isPresented: $logging) { ScreenTimeLogSheet() }
    }

    private func todayRow(settings: ScreenTimeSettings, now: Date, calendar: Calendar) -> some View {
        let today = settings.minutes(on: now, calendar: calendar)
        let yesterday = settings.minutes(on: DayMath.addDays(-1, to: now, calendar: calendar), calendar: calendar)
        return HStack(spacing: StandardSpacing.m) {
            if settings.uses(.dailyLimit) {
                ProgressRing(progress: min(Double(today ?? 0) / Double(max(settings.dailyGoalMinutes, 1)), 1), lineWidth: 6,
                             tint: (today ?? 0) > settings.dailyGoalMinutes ? StandardColor.warning : StandardColor.accent)
                    .frame(width: 44, height: 44)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(today.map(ScreenTimeSettings.duration) ?? "Not logged today").font(StandardFont.headline)
                Text(settings.uses(.dailyLimit) ? "Goal \(ScreenTimeSettings.duration(settings.dailyGoalMinutes))"
                     : yesterday.map { "Yesterday \(ScreenTimeSettings.duration($0))" } ?? "Log it from iOS Screen Time")
                    .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func percent(_ value: Double) -> String {
        let p = Int((value * 100).rounded())
        return p > 0 ? "+\(p)%" : "\(p)%"
    }
}

/// Enter a day's total from iOS Screen Time.
struct ScreenTimeLogSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var dayOffset = 0
    @State private var hours = 2
    @State private var minutes = 0

    var body: some View {
        let calendar = app.store.tasks.calendar
        let day = DayMath.addDays(-dayOffset, to: Date(), calendar: calendar)
        NavigationStack {
            Form {
                Picker("Day", selection: $dayOffset) {
                    Text("Today").tag(0)
                    Text("Yesterday").tag(1)
                    ForEach(2..<7, id: \.self) { back in
                        Text(DayMath.addDays(-back, to: Date(), calendar: calendar).formatted(.dateTime.weekday(.wide).day().month())).tag(back)
                    }
                }
                Section {
                    HStack {
                        Picker("Hours", selection: $hours) { ForEach(0..<24, id: \.self) { Text("\($0) h").tag($0) } }
                            .pickerStyle(.wheel)
                        Picker("Minutes", selection: $minutes) { ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { Text("\($0) min").tag($0) } }
                            .pickerStyle(.wheel)
                    }
                    .frame(height: 140)
                } footer: {
                    Text("Settings → Screen Time → See All App & Website Activity shows the total for each day.").sectionText()
                }
                if app.preferences.screenTime.minutes(on: day, calendar: calendar) != nil {
                    Button("Remove this day's entry", role: .destructive) {
                        app.preferences.screenTime.log(nil, on: day, calendar: calendar)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Log screen time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        app.preferences.screenTime.log(hours * 60 + minutes, on: day, calendar: calendar)
                        dismiss()
                    }
                    .accessibilityIdentifier("screenTime.save")
                }
            }
            .onChange(of: dayOffset, initial: true) { _, _ in
                if let value = app.preferences.screenTime.minutes(on: day, calendar: calendar) {
                    hours = value / 60
                    minutes = (value % 60) / 5 * 5
                }
            }
        }
    }
}
