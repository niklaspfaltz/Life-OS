import StandardCore
import StandardDesign
import StandardIntegrations
import SwiftUI

/// Home: mail that waits for the user's reply. Without a mailbox it offers to connect one, so
/// mail can be found at all; "Not now" takes the card off Home (the widget gallery has it).
struct MailWaitingCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    let now: Date
    @State private var showsAll = false
    @State private var connecting = false

    var body: some View {
        let mail = app.mail
        if !mail.hasAccounts {
            if mail.isAvailable { connect }
        } else {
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

    private var connect: some View {
        VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Waiting for your reply")
            StandardCard {
                VStack(alignment: .leading, spacing: StandardSpacing.s) {
                    Text("Connect your mailbox to see mail from people you have not answered yet, and get time to answer it in your day plan.")
                        .font(StandardFont.callout)
                        .foregroundStyle(StandardColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: StandardSpacing.xs))
                        : AnyLayout(HStackLayout(spacing: StandardSpacing.xs))
                    layout {
                        Button {
                            connecting = true
                        } label: {
                            Label("Connect mail", systemImage: "envelope")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityIdentifier("home.mail.connect")
                        Button("Not now") {
                            withAnimation(.snappy) { app.preferences.dashboardLayout.setVisible(.replies, false) }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityHint("Takes this card off Home. Edit Home to add it again.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .sheet(isPresented: $connecting) {
            NavigationStack {
                MailSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { connecting = false } }
                    }
            }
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
