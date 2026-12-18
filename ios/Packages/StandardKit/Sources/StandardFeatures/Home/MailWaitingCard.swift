import StandardCore
import StandardDesign
import StandardIntegrations
import SwiftUI

/// Home: mail that waits for the user's reply, and drafts ready to send (the user's own and
/// Claude's). Tapping a message answers it in Life OS; "New message" writes one. Without a
/// mailbox it offers to connect one, so mail can be found at all; "Not now" takes the card off
/// Home (the widget gallery has it).
struct MailWaitingCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.standardDensity) private var density
    let now: Date
    @State private var showsAll = false
    @State private var connecting = false
    @State private var composing: MailDraft?

    var body: some View {
        let mail = app.mail
        if !mail.drafts.isEmpty || mail.hasAccounts || mail.isAvailable {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                if !mail.drafts.isEmpty { drafts(mail.drafts) }
                if mail.hasAccounts {
                    waiting
                } else if mail.isAvailable {
                    connect
                }
            }
            .sheet(item: $composing) { draft in MailComposeView(draft: draft) }
        }
    }

    private var waiting: some View {
        let mail = app.mail
        let items = mail.waiting.sorted { $0.received > $1.received }
        let limit = app.preferences.mailSettings.recentCount
        let shown = showsAll ? items : Array(items.prefix(limit))
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Waiting for your reply", actionTitle: items.count > limit ? (showsAll ? "Less" : "All \(items.count)") : nil) {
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
                        Divider().padding(.leading, StandardSpacing.s)
                    }
                    ForEach(shown) { message in
                        row(message)
                        Divider().padding(.leading, StandardSpacing.s)
                    }
                    newMessageButton
                }
            }
        }
        .task { await mail.checkIfNeeded() }
    }

    /// Drafts ready to send, newest first: Claude's are marked.
    private func drafts(_ drafts: [MailDraft]) -> some View {
        VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader(drafts.contains { $0.author == .claude } ? "Drafts to check" : "Drafts")
            StandardCard(padding: StandardSpacing.xs) {
                VStack(spacing: 0) {
                    ForEach(drafts.prefix(5)) { draft in
                        draftRow(draft)
                        if draft.id != drafts.prefix(5).last?.id { Divider().padding(.leading, StandardSpacing.s) }
                    }
                    if drafts.count > 5 {
                        Text("\(drafts.count - 5) more in Settings → Mail")
                            .font(StandardFont.footnote)
                            .foregroundStyle(StandardColor.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(StandardSpacing.s)
                    }
                }
            }
        }
    }

    private func draftRow(_ draft: MailDraft) -> some View {
        Button {
            composing = draft
        } label: {
            HStack(alignment: .top, spacing: StandardSpacing.s) {
                Image(systemName: draft.author == .claude ? "sparkles" : "square.and.pencil")
                    .foregroundStyle(draft.author == .claude ? StandardColor.accent : StandardColor.textSecondary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(draft.title)
                            .font(StandardFont.headline)
                            .foregroundStyle(StandardColor.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: StandardSpacing.xs)
                        if draft.author == .claude {
                            Text("Claude")
                                .font(StandardFont.caption)
                                .foregroundStyle(StandardColor.accent)
                        }
                    }
                    Text(draft.mail.subject.isEmpty ? "No subject" : draft.mail.subject)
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
        .accessibilityLabel(draft.author == .claude ? "Draft by Claude, \(draft.title), \(draft.mail.subject)" : "Draft, \(draft.title), \(draft.mail.subject)")
        .accessibilityHint("Opens the draft to check and send")
    }

    private var newMessageButton: some View {
        Button {
            composing = MailDraft(mail: OutgoingMail())
        } label: {
            Label("New message", systemImage: "square.and.pencil")
                .font(StandardFont.callout.weight(.medium))
                .foregroundStyle(StandardColor.accent)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, StandardSpacing.s)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.mail.new")
    }

    /// A reply: the draft that already answers the message, else a new one from its mailbox.
    private func reply(to message: MailWaitingMessage) {
        composing = app.mail.drafts.first { $0.replyingTo == message.id }
            ?? MailDraft(accountID: message.accountID, mail: MailReply.to(message), replyingTo: message.id)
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
        let hasDraft = app.mail.drafts.contains { $0.replyingTo == message.id }
        return Button {
            reply(to: message)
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
                    if hasDraft {
                        Label("Draft ready", systemImage: "square.and.pencil")
                            .font(StandardFont.caption)
                            .foregroundStyle(StandardColor.accent)
                    }
                }
            }
            .padding(StandardSpacing.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(hasDraft ? "Opens the reply drafted for it" : "Opens a reply")
        .contextMenu {
            Button("Reply", systemImage: "arrowshape.turn.up.left") { reply(to: message) }
            Button("Open in Mail", systemImage: "envelope") { openURL(message.mailAppURL ?? URL(string: "message://")!) }
            Button("Set aside", systemImage: "checkmark") { app.mail.dismiss(message) }
        }
        .accessibilityAction(named: "Open in Mail") { openURL(message.mailAppURL ?? URL(string: "message://")!) }
        .accessibilityAction(named: "Set aside") { app.mail.dismiss(message) }
    }
}
