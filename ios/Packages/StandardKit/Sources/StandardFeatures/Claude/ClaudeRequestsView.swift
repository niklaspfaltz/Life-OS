import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// A change Claude wants to make, with Approve / Decline.
struct ProposalCard: View {
    let title: String
    var lines: [String] = []
    let detail: String
    let source: String?
    let decide: (Bool) -> Void

    var body: some View {
        StandardCard {
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                Label("Claude wants to make a change", systemImage: "sparkle").font(StandardFont.caption).foregroundStyle(StandardColor.accent)
                Text(title).font(StandardFont.headline)
                if !lines.isEmpty {
                    VStack(alignment: .leading, spacing: StandardSpacing.xxs) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .firstTextBaseline, spacing: StandardSpacing.xs) {
                                Text("•").foregroundStyle(StandardColor.textTertiary).accessibilityHidden(true)
                                Text(line).font(StandardFont.callout).foregroundStyle(StandardColor.textPrimary)
                            }
                        }
                    }
                }
                if !detail.isEmpty { Text(detail).font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary) }
                if let source { Text("From \(source)").font(StandardFont.caption).foregroundStyle(StandardColor.textTertiary) }
                HStack {
                    Button("Approve") { Haptics.success(); decide(true) }.buttonStyle(PrimaryButtonStyle())
                    Button("Decline") { decide(false) }.buttonStyle(SecondaryButtonStyle())
                }
            }
        }
    }
}

/// Everything waiting for the user's decision: changes and deletion requests from the
/// Claude apps the user connected.
struct ClaudeRequestsView: View {
    @Environment(AppModel.self) private var app
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        let deletions = app.store.claude.pendingDeletions()
        List {
            if deletions.isEmpty && app.bridge.awaiting.isEmpty {
                EmptyStateView(symbol: "checkmark.circle", title: "Nothing waiting", message: "Changes Claude asks for appear here for your approval.")
                    .listRowBackground(Color.clear)
            }
            if !app.bridge.awaiting.isEmpty {
                Section {
                    ForEach(app.bridge.awaiting) { change in
                        ProposalCard(title: change.summary, lines: change.detail, detail: change.reason, source: change.clientName) { approve in
                            Task { await app.bridge.decide(change.id, approve: approve) }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                } header: { Text("Changes requested").sectionText() }
            }
            if !deletions.isEmpty {
                Section {
                    ForEach(deletions) { pending in
                        VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                            Text("Delete “\(pending.entityTitle)”?").font(StandardFont.headline)
                            if let reason = pending.reason, !reason.isEmpty {
                                Text(reason).font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                            }
                            Text("Asked by \(pending.clientName) · \(pending.requestedAt.formatted(.relative(presentation: .named)))")
                                .font(StandardFont.caption).foregroundStyle(StandardColor.textTertiary)
                            HStack {
                                Button("Delete", role: .destructive) { resolve(pending, approve: true) }
                                    .buttonStyle(.borderedProminent).tint(StandardColor.destructive)
                                Button("Keep") { resolve(pending, approve: false) }
                                    .buttonStyle(.bordered)
                            }
                        }
                        .padding(.vertical, StandardSpacing.xs)
                    }
                } header: {
                    Text("Deletion requests")
                        .sectionText()
                } footer: {
                    Text("Claude can never delete anything by itself.")
                        .sectionText()
                }
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .navigationTitle("Claude requests")
        .errorAlert($error)
        .refreshable { await app.bridge.sync() }
    }

    private func resolve(_ pending: PendingDeletion, approve: Bool) {
        Task {
            do {
                try await app.bridge.resolveDeletion(pending, approve: approve)
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}
