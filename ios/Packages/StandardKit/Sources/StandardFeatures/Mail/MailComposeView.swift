import StandardCore
import StandardDesign
import StandardIntegrations
import SwiftUI

/// Writing mail in Life OS: a new message, a reply to mail that waits, or a draft Claude wrote.
/// Send delivers it from the mailbox's own server. "Save to Drafts" puts it into the mailbox's
/// Drafts folder and opens the mail app, where it waits ready to send. Where this build cannot
/// send, or no mailbox is connected, the mail app opens with the message filled in.
struct MailComposeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    /// The draft as it was opened: closing without changes needs no question.
    private let opened: MailDraft
    @State private var draft: MailDraft
    @State private var toText: String
    @State private var ccText: String
    @State private var showsCc: Bool
    @State private var working: String?
    @State private var error: String?
    @State private var notice: String?
    @State private var confirmClose = false
    @State private var confirmDelete = false

    init(draft: MailDraft) {
        opened = draft
        _draft = State(initialValue: draft)
        _toText = State(initialValue: RecipientField.text(draft.mail.to))
        _ccText = State(initialValue: RecipientField.text(draft.mail.cc))
        _showsCc = State(initialValue: !draft.mail.cc.isEmpty)
    }

    /// The draft with the addresses as typed.
    private var edited: MailDraft {
        var result = draft
        result.mail.to = RecipientField.parse(toText).addresses
        result.mail.cc = showsCc ? RecipientField.parse(ccText).addresses : []
        return result
    }

    private var unknownRecipients: [String] {
        RecipientField.parse(toText).unknown + (showsCc ? RecipientField.parse(ccText).unknown : [])
    }

    private var hasChanges: Bool {
        let current = edited
        return current.mail != opened.mail || current.accountID != opened.accountID || !unknownRecipients.isEmpty
    }

    private var isStored: Bool { app.mail.draft(opened.id) != nil }

    private var title: String {
        if opened.replyingTo != nil { return "Reply" }
        return isStored ? "Draft" : "New message"
    }

    var body: some View {
        let mail = app.mail
        let account = mail.account(for: edited)
        let mailApp = app.preferences.mailSettings.app.resolved(for: account)
        let sends = mail.canSend && account != nil
        NavigationStack {
            Form {
                if draft.author == .claude { claudeSection }
                if let original = mail.waitingMessage(draft.replyingTo) { replySection(original) }
                Section {
                    fromRow(account, sends: sends)
                    TextField("To", text: $toText, axis: .vertical)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("mail.compose.to")
                    if showsCc {
                        TextField("Cc", text: $ccText, axis: .vertical)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        Button("Add Cc") { showsCc = true }
                    }
                    TextField("Subject", text: $draft.mail.subject)
                        .accessibilityIdentifier("mail.compose.subject")
                } footer: {
                    if let first = unknownRecipients.first {
                        Text("“\(first)” is not an email address.").foregroundStyle(StandardColor.warning)
                    }
                }
                Section {
                    TextField("Message", text: $draft.mail.body, axis: .vertical)
                        .lineLimit(8...)
                        .accessibilityIdentifier("mail.compose.body")
                }
                Section {
                    if sends {
                        Button {
                            saveToDrafts(mailApp)
                        } label: {
                            Label("Save to Drafts and open \(mailApp.title)", systemImage: "tray.and.arrow.down")
                        }
                        .accessibilityIdentifier("mail.compose.saveToDrafts")
                    }
                    Button {
                        continueInApp(mailApp)
                    } label: {
                        Label("Continue in \(mailApp.title)", systemImage: "arrow.up.forward.app")
                    }
                    if isStored {
                        Button("Delete draft", role: .destructive) { confirmDelete = true }
                    }
                } footer: {
                    Text(footer(account: account, mailApp: mailApp, sends: sends)).sectionText()
                }
            }
            .scrollContentBackground(.hidden)
            .standardScreen()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: close).accessibilityIdentifier("mail.compose.close")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if sends {
                        Button("Send", action: send)
                            .disabled(toText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("mail.compose.send")
                    } else {
                        Button("Continue") { continueInApp(mailApp) }
                            .accessibilityHint("Opens \(mailApp.title) with the message filled in")
                    }
                }
            }
            .disabled(working != nil)
            .overlay {
                if let working {
                    VStack(spacing: StandardSpacing.s) {
                        ProgressView()
                        Text(working).font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                    }
                    .padding(StandardSpacing.l)
                    .background(StandardColor.surfaceElevated, in: RoundedRectangle(cornerRadius: StandardRadius.medium, style: .continuous))
                    .accessibilityElement(children: .combine)
                }
            }
            .interactiveDismissDisabled(hasChanges || working != nil)
            .confirmationDialog("Keep this draft?", isPresented: $confirmClose, titleVisibility: .visible) {
                Button("Keep draft") {
                    app.mail.saveDraft(edited)
                    dismiss()
                }
                Button(isStored ? "Discard changes" : "Discard", role: .destructive) { dismiss() }
            } message: {
                if let first = unknownRecipients.first {
                    Text("“\(first)” is not an email address and is not kept. A kept draft stays on Home until you send or delete it.")
                } else {
                    Text("A kept draft stays on Home until you send or delete it.")
                }
            }
            .confirmationDialog("Delete this draft?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete draft", role: .destructive) {
                    app.mail.deleteDraft(opened.id)
                    dismiss()
                }
            }
            .alert("Sent", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("OK") {
                    notice = nil
                    dismiss()
                }
            } message: {
                Text(notice ?? "")
            }
            .errorAlert($error)
        }
    }

    // MARK: Sections

    private var claudeSection: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: StandardSpacing.xxs) {
                    Text("Drafted by Claude").font(StandardFont.headline)
                    if let note = draft.note, !note.isEmpty {
                        Text(note).font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                    }
                    Text("Read it before you send it. Claude cannot send mail.")
                        .font(StandardFont.footnote)
                        .foregroundStyle(StandardColor.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "sparkles").foregroundStyle(StandardColor.accent)
            }
        }
    }

    private func replySection(_ original: MailWaitingMessage) -> some View {
        let account = app.mail.account(original.accountID)
        let reader = app.preferences.mailSettings.app.resolved(for: account)
        return Section {
            VStack(alignment: .leading, spacing: 2) {
                Text("Replying to \(original.from.displayName)")
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.textSecondary)
                Text(original.subject).font(StandardFont.headline)
                Text(original.received.formatted(.relative(presentation: .named)))
                    .font(StandardFont.caption)
                    .foregroundStyle(StandardColor.textTertiary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            if reader == .appleMail, let url = original.mailAppURL {
                Button {
                    openURL(url)
                } label: {
                    Label("Read it in Mail", systemImage: "envelope.open")
                }
            } else {
                Button {
                    openURL(reader.openURL)
                } label: {
                    Label("Read it in \(reader.title)", systemImage: "envelope.open")
                }
            }
        } footer: {
            Text("Life OS does not load message text. Read it in your mail app, then answer here.").sectionText()
        }
    }

    @ViewBuilder
    private func fromRow(_ account: MailAccount?, sends: Bool) -> some View {
        let enabled = app.mail.accounts.filter(\.isEnabled)
        if sends, enabled.count > 1 {
            Picker("From", selection: Binding(get: { account?.id }, set: { draft.accountID = $0 })) {
                ForEach(enabled) { mailbox in
                    Text(mailbox.address).tag(Optional(mailbox.id))
                }
            }
            .accessibilityIdentifier("mail.compose.from")
        } else if let account {
            InfoRow("From", value: account.address)
        }
    }

    private func footer(account: MailAccount?, mailApp: MailApp, sends: Bool) -> String {
        if sends, let account {
            return "Send delivers it from \(account.address). Save to Drafts puts it into that mailbox's Drafts folder, where \(mailApp.title) shows it ready to send. Continue opens a new message in \(mailApp.title) with everything filled in; the draft then moves there."
        }
        if app.mail.hasAccounts {
            return "Opens a new message in \(mailApp.title) with everything filled in; the draft then moves there."
        }
        return "Opens a new message in \(mailApp.title) with everything filled in. Connect a mailbox in Settings → Mail to send from Life OS."
    }

    // MARK: Actions

    private func close() {
        if hasChanges { confirmClose = true } else { dismiss() }
    }

    private func send() {
        let current = edited
        if let first = unknownRecipients.first {
            error = "“\(first)” is not an email address."
            return
        }
        if let problem = current.mail.problem() {
            error = problem
            return
        }
        working = "Sending…"
        Task {
            defer { working = nil }
            do {
                let note = try await app.mail.send(current)
                Haptics.success()
                if let note { notice = note } else { dismiss() }
            } catch {
                self.error = Self.describe(error)
            }
        }
    }

    private func saveToDrafts(_ mailApp: MailApp) {
        if let first = unknownRecipients.first {
            error = "“\(first)” is not an email address."
            return
        }
        let current = edited
        working = "Saving to Drafts…"
        Task {
            defer { working = nil }
            do {
                try await app.mail.saveToDrafts(current)
                Haptics.success()
                open(mailApp.openURL, fallback: MailApp.appleMail.openURL)
                dismiss()
            } catch {
                self.error = Self.describe(error)
            }
        }
    }

    /// A new message in the mail app with everything filled in; the draft moves there.
    private func continueInApp(_ mailApp: MailApp) {
        let current = edited
        guard let url = mailApp.composeURL(current.mail) else {
            error = "The message is too long to hand to \(mailApp.title). Save it to Drafts instead."
            return
        }
        let fallback = mailApp == .appleMail ? nil : MailApp.appleMail.composeURL(current.mail)
        openURL(url) { accepted in
            if accepted {
                handedOver(current)
            } else if let fallback {
                openURL(fallback) { opened in
                    if opened { handedOver(current) } else { error = "No mail app could open the message." }
                }
            } else {
                error = "No mail app could open the message."
            }
        }
    }

    private func handedOver(_ draft: MailDraft) {
        app.mail.deleteDraft(draft.id)
        dismiss()
    }

    private func open(_ url: URL, fallback: URL) {
        openURL(url) { accepted in
            if !accepted, url != fallback { openURL(fallback) }
        }
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
