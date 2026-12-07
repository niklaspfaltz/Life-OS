import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Suggestions for free time, each with Plan · Not today · Not interested. Turning an idea
/// down can be undone right here, or later in Settings → Planner → Day planner.
struct DaySuggestionList: View {
    @Environment(AppModel.self) private var app
    let suggestions: [DaySuggestion]
    @State private var turnedDown: DaySuggestion?
    @State private var planned: DaySuggestion?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(suggestions) { suggestion in
                DaySuggestionRow(suggestion: suggestion,
                                 plan: { plan(suggestion) },
                                 skip: { skip(suggestion) },
                                 notInterested: suggestion.canMarkNotInterested ? { notInterested(suggestion) } : nil)
                if suggestion.id != suggestions.last?.id { Divider().padding(.leading, DaySuggestionRow.textInset) }
            }
            if let planned {
                note("“\(planned.title)” is in your plan for \(planned.interval.start.formatted(date: .omitted, time: .shortened)).")
            }
            if let turnedDown {
                HStack(spacing: StandardSpacing.s) {
                    Text("“\(turnedDown.title)” won’t be suggested again.")
                        .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                    Spacer(minLength: StandardSpacing.xs)
                    Button("Undo") {
                        app.preferences.updatePlanning { $0.restoreInterest(turnedDown.refID) }
                        self.turnedDown = nil
                    }
                    .font(StandardFont.footnote.weight(.medium))
                    .foregroundStyle(StandardColor.accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .buttonStyle(.plain)
                }
                .padding(.top, StandardSpacing.xs)
            }
        }
        .errorAlert($error)
    }

    private func note(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle")
            .font(StandardFont.footnote)
            .foregroundStyle(StandardColor.textSecondary)
            .padding(.top, StandardSpacing.xs)
    }

    private func plan(_ suggestion: DaySuggestion) {
        perform($error) {
            try app.plan(suggestion)
            planned = suggestion
            turnedDown = nil
            Haptics.success()
        }
    }

    private func skip(_ suggestion: DaySuggestion) {
        app.skipForToday(suggestion)
        Haptics.selection()
    }

    private func notInterested(_ suggestion: DaySuggestion) {
        app.markNotInterested(suggestion)
        turnedDown = suggestion
        planned = nil
        Haptics.selection()
    }
}

/// One suggestion: what, when and why, and what to do with it.
struct DaySuggestionRow: View {
    static let textInset: CGFloat = 28 + StandardSpacing.s

    let suggestion: DaySuggestion
    let plan: () -> Void
    let skip: () -> Void
    /// nil for tasks, habits and goals: they are the user's own and are only skipped for a day.
    let notInterested: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: StandardSpacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: StandardSpacing.s) {
                Image(systemName: suggestion.symbol)
                    .foregroundStyle(StandardColor.accent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.title)
                        .font(StandardFont.callout.weight(.medium))
                        .foregroundStyle(StandardColor.textPrimary)
                    Text("\(DayText.timeRange(suggestion.interval.start, suggestion.interval.end)) · \(suggestion.reason)")
                        .font(StandardFont.footnote)
                        .foregroundStyle(StandardColor.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            FlowLayout(spacing: StandardSpacing.xs) {
                Button("Plan", action: plan)
                    .buttonStyle(SuggestionButtonStyle(prominent: true))
                    .accessibilityLabel("Plan \(suggestion.title)")
                Button("Not today", action: skip)
                    .buttonStyle(SuggestionButtonStyle(prominent: false))
                    .accessibilityLabel("Not today: \(suggestion.title)")
                if let notInterested {
                    Button("Not interested", action: notInterested)
                        .buttonStyle(SuggestionButtonStyle(prominent: false))
                        .accessibilityLabel("Not interested in \(suggestion.title)")
                        .accessibilityHint("It will not be suggested again.")
                }
            }
            .padding(.leading, Self.textInset)
        }
        .padding(.vertical, StandardSpacing.xs)
    }
}

/// Compact capsule buttons for suggestion rows; 44 pt tall like every tap target.
struct SuggestionButtonStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(StandardFont.footnote.weight(.medium))
            .foregroundStyle(prominent ? StandardColor.background : StandardColor.textPrimary)
            .padding(.horizontal, StandardSpacing.s)
            .frame(minHeight: 44)
            .background(prominent ? StandardColor.charcoal : StandardColor.surfaceElevated, in: Capsule())
            .overlay(Capsule().strokeBorder(prominent ? Color.clear : StandardColor.separator))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// "Workday · 4 h 30 min free" or "Public holiday · Fronleichnam".
struct DayKindLine: View {
    let availability: DayAvailability

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: availability.kind.symbol).foregroundStyle(StandardColor.accent)
        }
        .font(StandardFont.footnote)
        .foregroundStyle(StandardColor.textSecondary)
    }

    private var text: String {
        var parts = [availability.kind.title]
        if let reason = availability.freeBecause, availability.kind == .holiday || availability.kind == .vacation {
            parts.append(reason)
        }
        parts.append(availability.freeMinutes > 0 ? "\(ActivityIdea.duration(availability.freeMinutes)) free" : "no free time left")
        return parts.joined(separator: " · ")
    }
}

extension TimeCategory {
    /// Short label for the category chip of a calendar entry.
    var chipTitle: String {
        switch self {
        case .work: "Work"
        case .school: "School"
        case .vacation: "Time off"
        case .holiday: "Holiday"
        case .appointment: "Busy"
        case .flexible: "Doesn't block"
        }
    }
}
