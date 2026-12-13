import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// What the user's days should be about (`LifeFocus`), as cards: two per row, one at the
/// largest text sizes. Up to three can be picked; ideas of those kinds come first in the day
/// planner, and Home starts with the cards that matter for them.
struct LifeFocusGrid: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let chosen = app.preferences.planning.focuses
        let columns = Array(repeating: GridItem(.flexible(), spacing: StandardSpacing.s, alignment: .top),
                            count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
        LazyVGrid(columns: columns, spacing: StandardSpacing.s) {
            ForEach(LifeFocus.allCases) { focus in
                card(focus, selected: chosen.contains(focus), full: chosen.count >= LifeFocus.limit)
            }
        }
    }

    private func card(_ focus: LifeFocus, selected: Bool, full: Bool) -> some View {
        Button { toggle(focus) } label: {
            VStack(alignment: .leading, spacing: StandardSpacing.xxs) {
                HStack(alignment: .top) {
                    Image(systemName: focus.symbol)
                        .font(.title3)
                        .foregroundStyle(selected ? StandardColor.background : StandardColor.accent)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(StandardColor.background)
                    }
                }
                .accessibilityHidden(true)
                Text(focus.title)
                    .font(StandardFont.headline)
                    .foregroundStyle(selected ? StandardColor.background : StandardColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(focus.summary)
                    .font(StandardFont.footnote)
                    .foregroundStyle(selected ? StandardColor.background.opacity(0.8) : StandardColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(StandardSpacing.m)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .background(selected ? StandardColor.charcoal : StandardColor.surface,
                        in: RoundedRectangle(cornerRadius: StandardRadius.large, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: StandardRadius.large, style: .continuous)
                .strokeBorder(selected ? Color.clear : StandardColor.separator))
            .contentShape(RoundedRectangle(cornerRadius: StandardRadius.large, style: .continuous))
            // Three are picked: the others wait until one is dropped.
            .opacity(!selected && full ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(!selected && full ? "Three are picked. Drop one first." : "")
        .accessibilityIdentifier("focus.\(focus.rawValue)")
    }

    private func toggle(_ focus: LifeFocus) {
        let before = app.preferences.planning.focuses
        app.preferences.updatePlanning { $0.toggleFocus(focus) }
        let after = app.preferences.planning.focuses
        guard after != before else { return }
        Haptics.selection()
        // Home follows the focuses until the user arranges it: only a Home that is exactly what
        // the earlier focuses made changes.
        if app.preferences.dashboardLayout == DashboardLayout.starting(with: before) {
            withAnimation(.snappy) { app.preferences.dashboardLayout = DashboardLayout.starting(with: after) }
        }
    }
}
