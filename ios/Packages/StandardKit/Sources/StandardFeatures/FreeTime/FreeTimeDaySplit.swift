import SwiftUI
import StandardCore
import StandardDesign

/// Where a day's active hours went: calendar entries that concern the user and focus sessions
/// count by themselves; the rest is free time, the only part to log.
struct FreeTimeDaySplit: View {
    let overview: FreeTimeDayOverview
    /// Free time logged so far; the evening reflection passes what is being entered.
    var loggedMinutes: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: StandardSpacing.s) {
            FreeTimeDayBar(overview: overview).frame(height: 10)
            if overview.calendarMinutes > 0 {
                row("Calendar", minutes: overview.calendarMinutes) {
                    Circle().fill(StandardColor.textTertiary)
                }
            }
            if overview.sleepMinutes > 0 {
                row("Sleep", minutes: overview.sleepMinutes) { Circle().fill(.indigo) }
            }
            if overview.travelMinutes > 0 {
                row("Planned travel", minutes: overview.travelMinutes) { Circle().fill(.teal) }
            }
            if overview.focusMinutes > 0 {
                row("Focus", minutes: overview.focusMinutes, detail: focusDetail) {
                    Circle().fill(StandardColor.accent)
                }
            }
            row("Free time", minutes: overview.freeMinutes) {
                Circle().strokeBorder(StandardColor.textTertiary, lineWidth: 1.5)
            }
            Text(footnote)
                .font(StandardFont.footnote)
                .foregroundStyle(StandardColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, StandardSpacing.xxs)
    }

    private func row<Dot: View>(_ title: String, minutes: Int, detail: String? = nil, @ViewBuilder dot: () -> Dot) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: StandardSpacing.xs) {
            dot().frame(width: 8, height: 8).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail).font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                }
            }
            Spacer(minLength: StandardSpacing.s)
            Text(FreeTimeLog.duration(minutes)).monospacedDigit().foregroundStyle(StandardColor.textSecondary)
        }
        .font(StandardFont.callout)
        .accessibilityElement(children: .combine)
    }

    /// What the focus time was for, e.g. "Homework 2 h · Reading 30 min".
    private var focusDetail: String? {
        guard overview.focus.contains(where: { $0.label != FreeTimeDayOverview.unlabeledFocus }) else { return nil }
        return overview.focus.prefix(3).map { "\($0.label) \(FreeTimeLog.duration($0.minutes))" }.joined(separator: " · ")
    }

    private var footnote: String {
        let logged = loggedMinutes ?? overview.loggedMinutes
        var parts = ["Logged \(FreeTimeLog.duration(logged)) of \(FreeTimeLog.duration(overview.freeMinutes)) free time."]
        if let screen = overview.screenTimeMinutes { parts.append("Screen time \(FreeTimeLog.duration(screen)).") }
        parts.append("Productive time totals \(FreeTimeLog.duration(overview.productiveMinutes)) in your active hours. Overlaps count once.")
        if overview.recordedSleepMinutes > 0 {
            parts.append("You slept \(FreeTimeLog.duration(overview.recordedSleepMinutes)) today. Sleep during active hours counts as productive.")
        }
        if overview.travelMinutes > 0 { parts.append("Travel is estimated from trips linked to events.") }
        return parts.joined(separator: " ")
    }
}

/// Calendar, sleep, travel and focus share the bar. The empty part represents free time.
private struct FreeTimeDayBar: View {
    let overview: FreeTimeDayOverview

    var body: some View {
        GeometryReader { geometry in
            let total = Double(max(overview.activeMinutes, 1))
            HStack(spacing: 2) {
                if overview.calendarMinutes > 0 {
                    Capsule().fill(StandardColor.textTertiary)
                        .frame(width: max(geometry.size.width * Double(overview.calendarMinutes) / total - 2, 2))
                }
                if overview.sleepMinutes > 0 {
                    Capsule().fill(.indigo)
                        .frame(width: max(geometry.size.width * Double(overview.sleepMinutes) / total - 2, 2))
                }
                if overview.travelMinutes > 0 {
                    Capsule().fill(.teal)
                        .frame(width: max(geometry.size.width * Double(overview.travelMinutes) / total - 2, 2))
                }
                if overview.focusMinutes > 0 {
                    Capsule().fill(StandardColor.accent)
                        .frame(width: max(geometry.size.width * Double(overview.focusMinutes) / total - 2, 2))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Capsule().fill(StandardColor.separator))
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}
