import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import SwiftUI

/// The accent presets as swatches (Settings → Look). Each swatch is a 44 pt target.
struct AccentPicker: View {
    @Binding var selection: AccentPreset

    private let columns = [GridItem(.adaptive(minimum: 44), spacing: StandardSpacing.xxs)]

    var body: some View {
        VStack(alignment: .leading, spacing: StandardSpacing.xs) {
            // Stacks at accessibility text sizes instead of truncating.
            InfoRow("Accent colour", value: selection.title)
                .accessibilityElement(children: .combine)
            LazyVGrid(columns: columns, alignment: .leading, spacing: StandardSpacing.xxs) {
                ForEach(AccentPreset.allCases) { preset in
                    swatch(preset)
                }
            }
        }
        .padding(.vertical, StandardSpacing.xxs)
    }

    private func swatch(_ preset: AccentPreset) -> some View {
        let isSelected = preset == selection
        return Button {
            selection = preset
            Haptics.selection()
        } label: {
            Circle()
                .fill(StandardColor.accent(for: preset))
                .frame(width: 30, height: 30)
                .overlay {
                    if isSelected {
                        Circle().strokeBorder(StandardColor.textPrimary, lineWidth: 2).padding(-5)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.title)
        .accessibilityHint(preset.summary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Look-and-layout changes Claude made with the user's approval, newest first, each with Undo.
struct LayoutHistoryView: View {
    @Environment(AppModel.self) private var app
    @State private var error: String?
    @State private var notice: String?

    var body: some View {
        let preferences = app.preferences
        let revisions = Array(preferences.layoutHistory.revisions.reversed())
        Form {
            if revisions.isEmpty {
                Section {
                    Text("Claude has not changed the look or layout yet.")
                        .foregroundStyle(StandardColor.textSecondary)
                }
            }
            ForEach(revisions) { revision in
                Section {
                    VStack(alignment: .leading, spacing: StandardSpacing.xxs) {
                        Text(revision.summary).font(StandardFont.headline)
                        Text("\(revision.requestedBy) · \(revision.date.formatted(date: .abbreviated, time: .shortened))")
                            .font(StandardFont.footnote)
                            .foregroundStyle(StandardColor.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    ForEach(revision.changes, id: \.self) { line in
                        Text(line).font(StandardFont.callout)
                    }
                    if let undoneAt = revision.undoneAt {
                        Text("Undone \(undoneAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(StandardFont.footnote)
                            .foregroundStyle(StandardColor.textSecondary)
                    } else if preferences.canUndoLayoutChange(revision.id) {
                        Button("Undo this change") { undo(revision) }
                    } else {
                        Text("Changed again since, so there is nothing left to undo.")
                            .font(StandardFont.footnote)
                            .foregroundStyle(StandardColor.textSecondary)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Changes by Claude")
        .errorAlert($error)
        .alert("Change undone", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notice ?? "")
        }
    }

    private func undo(_ revision: AppLayoutRevision) {
        perform($error) {
            let restored = try app.preferences.undoLayoutChange(revision.id)
            Haptics.success()
            let kept = revision.changedFields.filter { !restored.contains($0) }
            guard !kept.isEmpty else { return }
            notice = "Restored: \(AppLayoutChanges.list(restored.map(\.title))). "
                + "Kept as it is now, because it was changed again since: \(AppLayoutChanges.list(kept.map(\.title)))."
        }
    }
}
