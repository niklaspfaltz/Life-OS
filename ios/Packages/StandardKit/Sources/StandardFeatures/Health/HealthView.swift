import Charts
import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Sleep, activity and workouts read from Apple Health. Nothing is stored or uploaded;
/// Claude sees health data only with the separate permission in Settings → Claude.
struct HealthView: View {
    @Environment(AppModel.self) private var app
    @State private var days: [HealthDaySummary] = []
    @State private var nights: [SleepNight] = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: StandardSpacing.xl) {
                if !app.health.isAvailable {
                    EmptyStateView(symbol: "heart.slash", title: "Health is not available", message: "Apple Health is not available on this device.")
                } else if !app.preferences.healthConnected {
                    connect
                } else if loading && days.isEmpty {
                    LoadingStateView(rows: 5)
                } else {
                    sleepSection
                    activitySection
                    workoutsSection
                    Text("Read from Apple Health on this device. STANDARD keeps no copy.")
                        .font(StandardFont.footnote).foregroundStyle(StandardColor.textTertiary)
                }
            }
            .padding(.horizontal, StandardSpacing.screenMargin)
            .padding(.vertical, StandardSpacing.m)
        }
        .standardScreen()
        .navigationTitle("Health")
        .task(id: app.preferences.healthConnected) { await load() }
        .refreshable { await load() }
        .errorAlert($error)
    }

    private var connect: some View {
        VStack(spacing: StandardSpacing.m) {
            EmptyStateView(symbol: "heart", title: "Connect Apple Health",
                           message: "See sleep, steps, activity and workouts next to your plans. Read-only: STANDARD never writes to Health.")
            Button("Connect Apple Health") {
                Task {
                    do {
                        try await app.health.requestAuthorization()
                        app.preferences.healthConnected = true
                        app.refreshSnapshot()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }

    private func load() async {
        guard app.preferences.healthConnected, app.health.isAvailable else { return }
        loading = true
        async let summaries = app.health.daySummaries(days: 14)
        async let sleep = app.health.sleepNights(days: 14)
        days = await summaries
        nights = await sleep ?? []
        loading = false
    }

    private var sleepSection: some View {
        let summary = SleepAnalyzer.summary(of: Array(nights.suffix(7)), calendar: app.store.tasks.calendar)
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Sleep")
            StandardCard {
                VStack(alignment: .leading, spacing: StandardSpacing.m) {
                    StatRow {
                        StatTile("Last night", value: nights.last.map { DurationText.hoursMinutes($0.asleep) } ?? "—", provenance: .recorded)
                        StatTile("7-night average", value: summary.averageAsleep.map(DurationText.hoursMinutes) ?? "—")
                        StatTile("Bedtime spread", value: summary.bedtimeVariabilityMinutes.map { "±\(Int($0.rounded())) min" } ?? "—")
                    }
                    if nights.isEmpty {
                        Text("No sleep recorded in the last two weeks.").font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                    } else {
                        Chart(nights, id: \.day) { night in
                            BarMark(x: .value("Night", night.day, unit: .day), y: .value("Hours", night.asleep / 3600))
                                .foregroundStyle(StandardColor.slateBlue.gradient)
                                .cornerRadius(3)
                        }
                        .chartYAxis { AxisMarks(position: .leading) }
                        .frame(height: 140)
                        .accessibilityLabel("Hours asleep per night, last two weeks")
                    }
                }
            }
        }
    }

    private var activitySection: some View {
        let today = days.last
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Today")
            StandardCard {
                VStack(alignment: .leading, spacing: StandardSpacing.m) {
                    StatRow {
                        StatTile("Steps", value: today?.steps.map { $0.formatted() } ?? "—")
                        StatTile("Active energy", value: today?.activeEnergyKilocalories.map { "\(Int($0.rounded())) kcal" } ?? "—")
                    }
                    StatRow {
                        StatTile("Exercise", value: today?.exerciseMinutes.map { "\($0) min" } ?? "—")
                        StatTile("Resting HR", value: today?.restingHeartRate.map { "\(Int($0.rounded())) bpm" } ?? "—")
                    }
                    let stepDays = days.filter { $0.steps != nil }
                    if !stepDays.isEmpty {
                        Chart(stepDays, id: \.day) { day in
                            BarMark(x: .value("Day", day.day, unit: .day), y: .value("Steps", day.steps ?? 0))
                                .foregroundStyle(StandardColor.olive.gradient)
                                .cornerRadius(3)
                        }
                        .chartYAxis { AxisMarks(position: .leading) }
                        .frame(height: 120)
                        .accessibilityLabel("Steps per day, last two weeks")
                    }
                }
            }
        }
    }

    private var workoutsSection: some View {
        let workouts = days.flatMap(\.workouts).sorted { $0.start > $1.start }
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Workouts")
            StandardCard(padding: StandardSpacing.s) {
                if workouts.isEmpty {
                    Text("No workouts in the last two weeks.").font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                        .padding(StandardSpacing.xs)
                } else {
                    VStack(spacing: 0) {
                        ForEach(workouts.prefix(10), id: \.start) { workout in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(workout.activityName).font(StandardFont.callout)
                                    Text(workout.start.formatted(.dateTime.weekday(.abbreviated).day().month().hour().minute()))
                                        .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(DurationText.hoursMinutes(workout.duration)).font(StandardFont.footnote.monospacedDigit())
                                    if let distance = workout.distanceMeters, distance > 0 {
                                        Text(Measurement(value: distance, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road)))
                                            .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                                    }
                                }
                            }
                            .padding(StandardSpacing.xs)
                        }
                    }
                }
            }
        }
    }
}
