import StandardCore
import StandardDesign
import StandardIntegrations
import SwiftUI

/// Home: mail that waits for the user's reply. Shown only when a mailbox is connected.
struct MailWaitingCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    let now: Date
    @State private var showsAll = false

    var body: some View {
        let mail = app.mail
        if mail.hasAccounts {
            let items = mail.waiting
            let shown = showsAll ? Array(items.prefix(15)) : Array(items.prefix(4))
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                SectionHeader("Waiting for your reply", actionTitle: items.count > 4 ? (showsAll ? "Less" : "All \(items.count)") : nil) {
                    showsAll.toggle()
                }
                StandardCard(padding: StandardSpacing.xs) {
                    VStack(spacing: 0) {
                        if items.isEmpty {
                            Text(emptyText)
                                .font(StandardFont.callout)
                                .foregroundStyle(StandardColor.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(StandardSpacing.s)
                        }
                        ForEach(shown) { message in
                            row(message)
                            if message.id != shown.last?.id { Divider().padding(.leading, StandardSpacing.s) }
                        }
                    }
                }
            }
            .task { await mail.checkIfNeeded() }
        }
    }

    private var emptyText: String {
        if !app.mail.checking.isEmpty { return "Checking your mail…" }
        if app.mail.accounts.contains(where: { $0.lastError != nil }) { return "A mailbox could not be checked. See Settings → Mail." }
        return "Nothing waits for your reply."
    }

    private func row(_ message: MailWaitingMessage) -> some View {
        Button {
            openURL(message.mailAppURL ?? URL(string: "message://")!)
        } label: {
            HStack(alignment: .top, spacing: StandardSpacing.s) {
                Circle()
                    .fill(message.isUnread ? StandardColor.accent : Color.clear)
                    .frame(width: 8, height: 8)
                    .padding(.top, 6)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(message.from.displayName)
                            .font(StandardFont.headline)
                            .foregroundStyle(StandardColor.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: StandardSpacing.xs)
                        Text(message.received.formatted(.relative(presentation: .named)))
                            .font(StandardFont.caption)
                            .foregroundStyle(StandardColor.textTertiary)
                    }
                    Text(message.subject)
                        .font(StandardFont.callout)
                        .foregroundStyle(StandardColor.textSecondary)
                        .lineLimit(2)
                }
            }
            .padding(StandardSpacing.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens Mail")
        .contextMenu {
            Button("Open in Mail", systemImage: "envelope") { openURL(message.mailAppURL ?? URL(string: "message://")!) }
            Button("Set aside", systemImage: "checkmark") { app.mail.dismiss(message) }
        }
        .accessibilityAction(named: "Set aside") { app.mail.dismiss(message) }
    }
}
