import Charts
import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Weekly and monthly summaries computed from recorded data (StandardCore `InsightsCalculator`).
/// Every number is either recorded or marked as an estimate; nothing is invented.
struct InsightsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var period: Period = .week
    @State private var anchor = Date()
    @State private var sleepNights: [SleepNight]?

    enum Period: String, CaseIterable { case week, month }

    var body: some View {
        let _ = app.store.changes.revision
        let calendar = app.store.tasks.calendar
        let input = app.store.exporter.insightsInput(sleepNights: app.preferences.healthConnected ? sleepNights : nil)
        let summary = period == .week
            ? InsightsCalculator.weekly(containing: anchor, input: input, calendar: calendar, now: Date())
            : InsightsCalculator.monthly(containing: anchor, input: input, calendar: calendar, now: Date())
        ScrollView {
            VStack(alignment: .leading, spacing: StandardSpacing.xl) {
                Picker("Period", selection: $period) {
                    Text("Week").tag(Period.week)
                    Text("Month").tag(Period.month)
                }
                .pickerStyle(.segmented)
                HStack {
                    Button { shift(-1, calendar: calendar) } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Previous")
                    Spacer(minLength: 0)
                    Text(title(summary.period, calendar: calendar)).font(StandardFont.headline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { shift(1, calendar: calendar) } label: {
                        Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .disabled(summary.period.end > Date())
                    .accessibilityLabel("Next")
                }
                .foregroundStyle(StandardColor.textPrimary)
                // One column at accessibility text sizes: two would break the labels mid-word.
                ColumnsLayout(columns: dynamicTypeSize.isAccessibilitySize ? 1 : 2) {
                    tile("Tasks completed", "\(summary.tasksCompleted)", change: summary.tasksCompletedChange)
                    tile("Focus", DurationText.hoursMinutes(Double(summary.focusMinutes) * 60), change: summary.focusMinutesChange, unit: "min")
                    metricTile("Habit completion", summary.habitCompletionRate) { "\(Int(($0 * 100).rounded()))%" }
                    metricTile("Average sleep", summary.averageSleepHours) { DurationText.hoursMinutes($0 * 3600) }
                    tile("Journal entries", "\(summary.journalEntries)", change: nil)
                    metricTile("Goal progress", summary.averageGoalProgress) { "\(Int(($0 * 100).rounded()))%" }
                }
                VStack(alignment: .leading, spacing: StandardSpacing.s) {
                    SectionHeader("Completed tasks per day")
                    StandardCard {
                        Chart(summary.days, id: \.day) { day in
                            BarMark(x: .value("Day", day.day, unit: .day), y: .value("Tasks", day.tasksCompleted))
                                .foregroundStyle(StandardColor.charcoal.opacity(0.8))
                                .cornerRadius(3)
                        }
                        .frame(height: 140)
                        .accessibilityLabel("Completed tasks per day")
                    }
                }
                VStack(alignment: .leading, spacing: StandardSpacing.s) {
                    SectionHeader("Focus minutes per day")
                    StandardCard {
                        Chart(summary.days, id: \.day) { day in
                            LineMark(x: .value("Day", day.day, unit: .day), y: .value("Minutes", day.focusMinutes))
                                .foregroundStyle(StandardColor.accent)
                                .interpolationMethod(.monotone)
                            PointMark(x: .value("Day", day.day, unit: .day), y: .value("Minutes", day.focusMinutes))
                                .foregroundStyle(StandardColor.accent)
                        }
                        .frame(height: 140)
                        .accessibilityLabel("Focus minutes per day")
                    }
                }
                if !summary.focusMinutesByCategory.isEmpty {
                    VStack(alignment: .leading, spacing: StandardSpacing.s) {
                        SectionHeader("Focus by category")
                        StandardCard {
                            VStack(spacing: StandardSpacing.xs) {
                                ForEach(summary.focusMinutesByCategory.sorted { $0.value > $1.value }, id: \.key) { entry in
                                    HStack {
                                        Text(entry.key)
                                        Spacer()
                                        Text("\(entry.value) min").monospacedDigit().foregroundStyle(StandardColor.textSecondary)
                                    }
                                    .font(StandardFont.callout)
                                }
                            }
                        }
                    }
                }
                if summary.tasksOverdueAtEnd > 0 {
                    Text("\(summary.tasksOverdueAtEnd) tasks were overdue at the end of this period.")
                        .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                }
            }
            .padding(.horizontal, StandardSpacing.screenMargin)
            .padding(.vertical, StandardSpacing.m)
        }
        .standardScreen()
        .navigationTitle("Insights")
        .task(id: app.preferences.healthConnected) {
            sleepNights = app.preferences.healthConnected ? await app.health.sleepNights(days: 70) : nil
        }
    }

    private func shift(_ direction: Int, calendar: Calendar) {
        anchor = calendar.date(byAdding: period == .week ? .weekOfYear : .month, value: direction, to: anchor) ?? anchor
    }

    private func title(_ interval: DateInterval, calendar: Calendar) -> String {
        if period == .month { return interval.start.formatted(.dateTime.month(.wide).year()) }
        let last = interval.end.addingTimeInterval(-1)
        return "\(interval.start.formatted(.dateTime.day().month(.abbreviated))) – \(last.formatted(.dateTime.day().month(.abbreviated)))"
    }

    private func tile(_ label: String, _ value: String, change: Int?, unit: String = "") -> some View {
        StandardCard {
            StatTile(label, value: value, footnote: change.map { $0 == 0 ? "Same as before" : "\($0 > 0 ? "+" : "")\($0)\(unit.isEmpty ? "" : " \(unit)") vs previous" })
        }
    }

    private func metricTile(_ label: String, _ metric: Metric?, format: (Double) -> String) -> some View {
        StandardCard {
            StatTile(label, value: metric.map { format($0.value) } ?? "—", footnote: metric == nil ? "No data" : nil, provenance: metric?.provenance)
        }
    }
}
