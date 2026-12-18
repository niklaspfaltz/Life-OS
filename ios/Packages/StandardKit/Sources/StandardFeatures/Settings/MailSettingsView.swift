import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import SwiftUI

/// Settings → Mail: the mailboxes Life OS reads to show mail that waits for a reply, the one
/// new mail is sent from, the app drafts open in, and the drafts on this device.
struct MailSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var adding = false
    @State private var composing: MailDraft?

    var body: some View {
        let mail = app.mail
        @Bindable var preferences = app.preferences
        Form {
            if !mail.isAvailable {
                Section {
                    Text("Mail is not available in this build.").foregroundStyle(StandardColor.textSecondary)
                }
            }
            Section {
                ForEach(mail.accounts) { account in
                    NavigationLink {
                        MailAccountDetailView(id: account.id)
                    } label: {
                        MailAccountRow(account: account, checking: mail.checking.contains(account.id))
                    }
                }
                Button {
                    adding = true
                } label: {
                    Label("Add mailbox", systemImage: "plus")
                }
                .disabled(!mail.isAvailable || mail.accounts.count >= MailAccount.maxAccounts)
                .accessibilityIdentifier("mail.add")
            } header: { Text("Mailboxes").sectionText() } footer: {
                Text("Life OS reads only the sender, subject and time of unanswered mail from the last two weeks, to show on Home what waits for your reply, and leaves out spam and advertising. It never reads the message text and never deletes mail. Passwords and sign-ins stay in this device's Keychain. Claude sees none of it unless you turn on Mail under Settings → Claude.")
                    .sectionText()
            }
            if mail.hasAccounts {
                Section {
                    Stepper("Recent messages on Home · \(preferences.mailSettings.recentCount)",
                            value: $preferences.mailSettings.recentCount, in: 1...50)
                    let enabled = mail.accounts.filter(\.isEnabled)
                    if mail.canSend, !enabled.isEmpty {
                        Picker("Send from", selection: Binding(get: { mail.sendingAccount?.id },
                                                               set: { id in if let id { mail.setSendingAccount(id) } })) {
                            ForEach(enabled) { account in
                                Text(account.address).tag(Optional(account.id))
                            }
                        }
                        .accessibilityIdentifier("mail.sendFrom")
                    }
                    Picker("Mail app", selection: $preferences.mailSettings.app) {
                        ForEach(MailApp.allCases, id: \.self) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }
                    .accessibilityIdentifier("mail.app")
                } header: {
                    Text("Writing").sectionText()
                } footer: {
                    Text(writingFooter).sectionText()
                }
            }
            if !mail.drafts.isEmpty {
                Section {
                    ForEach(mail.drafts) { draft in
                        Button {
                            composing = draft
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(draft.title).foregroundStyle(StandardColor.textPrimary)
                                Text(draftDetail(draft)).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                            }
                        }
                    }
                } header: { Text("Drafts").sectionText() }
            }
            if !app.preferences.mailDismissed.isEmpty {
                Section {
                    Button("Show set-aside mail again (\(app.preferences.mailDismissed.count))") { mail.restoreDismissed() }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Mail")
        .refreshable { await mail.checkAll() }
        .sheet(isPresented: $adding) {
            NavigationStack {
                MailProviderPicker { adding = false }
            }
        }
        .sheet(item: $composing) { draft in MailComposeView(draft: draft) }
    }

    private var writingFooter: String {
        let mail = app.mail
        if mail.canSend {
            return "New mail goes out from this mailbox; a reply goes out from the mailbox the message came to. Life OS sends only when you tap Send, and after a reply it marks the message as answered. Save to Drafts puts a message into the mailbox's Drafts folder and opens the mail app. Automatic opens Gmail for Gmail, Outlook for Outlook and Mail for the rest."
        }
        return "Messages you write open in this app, filled in. Automatic opens Gmail for Gmail, Outlook for Outlook and Mail for the rest."
    }

    private func draftDetail(_ draft: MailDraft) -> String {
        var parts: [String] = []
        if draft.author == .claude { parts.append("By Claude") }
        parts.append(draft.mail.subject.isEmpty ? "No subject" : draft.mail.subject)
        parts.append(draft.updatedAt.formatted(.relative(presentation: .named)))
        return parts.joined(separator: " · ")
    }
}

private struct MailAccountRow: View {
    let account: MailAccount
    let checking: Bool

    var body: some View {
        HStack(spacing: StandardSpacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(account.displayName)
                    .foregroundStyle(account.isEnabled ? StandardColor.textPrimary : StandardColor.textTertiary)
                Text(detail).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                if let error = account.lastError {
                    Text(error).font(StandardFont.caption).foregroundStyle(StandardColor.warning)
                }
            }
            Spacer()
            if checking { ProgressView().accessibilityLabel("Checking") }
        }
    }

    private var detail: String {
        var parts = [MailProvider.provider(id: account.providerID)?.name ?? account.host]
        if !account.isEnabled { parts.append("Off") }
        if let date = account.lastCheck { parts.append("checked " + date.formatted(.relative(presentation: .named))) }
        return parts.joined(separator: " · ")
    }
}

/// Step 1 of adding a mailbox: the provider.
struct MailProviderPicker: View {
    @Environment(AppModel.self) private var app
    let done: () -> Void

    var body: some View {
        List {
            Section {
                ForEach(app.mail.providers) { provider in
                    NavigationLink(provider.name) { AddMailAccountView(provider: provider, done: done) }
                }
            } footer: {
                Text("Proton Mail cannot be read on iPhone by other apps, because it needs Proton Mail Bridge on a computer.")
                    .sectionText()
            }
        }
        .navigationTitle("Add mailbox")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: done) } }
    }
}

/// Step 2: address and password (or app password), or the provider's sign-in page.
struct AddMailAccountView: View {
    @Environment(AppModel.self) private var app
    let provider: MailProvider
    let done: () -> Void

    @State private var address = ""
    @State private var password = ""
    @State private var label = ""
    @State private var host = ""
    @State private var port = "993"
    @State private var username = ""
    @State private var working = false
    @State private var error: String?

    private var isCustom: Bool { provider.id == MailProvider.custom.id }
    private var signIn: OAuthProviderID? {
        provider.oauth.flatMap { app.mail.oauth[$0] != nil && app.mail.providers.contains(provider) ? $0 : nil }
    }

    var body: some View {
        Form {
            Section {
                ForEach(Array(provider.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: StandardSpacing.s) {
                        Text("\(index + 1)").font(StandardFont.headline).foregroundStyle(StandardColor.accent).frame(width: 20)
                        Text(step)
                    }
                    .accessibilityElement(children: .combine)
                }
                if provider.id == "icloud", let url = URL(string: "https://account.apple.com/") {
                    Link("Open Apple Account for an app password", destination: url)
                }
            } header: { Text("How to connect").sectionText() }

            Section {
                TextField("Email address", text: $address)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Name (optional, e.g. Work)", text: $label)
            }

            if let signIn {
                Section {
                    Button(signIn == .google ? "Sign in with Google" : "Sign in with Microsoft", action: connectWithSignIn)
                        .disabled(working || !MailProvider.isValidAddress(address))
                } footer: {
                    Text("The sign-in page is the provider's own; Life OS never sees your password.").sectionText()
                }
            }

            if provider.supportsPassword {
                Section {
                    SecureField(provider.passwordKind == .app ? "App password" : "Password", text: $password)
                        .textContentType(.password)
                    if isCustom {
                        TextField("IMAP server, e.g. imap.example.org", text: $host)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        TextField("Port", text: $port).keyboardType(.numberPad)
                        TextField("User name (if not the address)", text: $username)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Button("Connect", action: connectWithPassword)
                        .disabled(working || !MailProvider.isValidAddress(address) || password.isEmpty || (isCustom && host.isEmpty))
                } header: {
                    Text(signIn != nil ? "Or with an app password" : "Sign-in").sectionText()
                } footer: {
                    Text("Only encrypted connections (SSL/TLS) are used. The password is kept in this device's Keychain.").sectionText()
                }
            }

            if working {
                Section {
                    HStack(spacing: StandardSpacing.s) {
                        ProgressView()
                        Text("Connecting…").foregroundStyle(StandardColor.textSecondary)
                    }
                }
            }
        }
        .navigationTitle(provider.name)
        .navigationBarTitleDisplayMode(.inline)
        .errorAlert($error)
    }

    private func connectWithPassword() {
        run {
            try await app.mail.addWithPassword(provider: provider, address: address, password: password,
                                               username: isCustom ? username : nil, host: isCustom ? host : nil,
                                               port: isCustom ? Int(port) : nil, label: label)
        }
    }

    private func connectWithSignIn() {
        run { try await app.mail.addWithSignIn(provider: provider, address: address, label: label) }
    }

    private func run(_ body: @escaping () async throws -> MailAccount) {
        working = true
        Task {
            defer { working = false }
            do {
                _ = try await body()
                password = ""
                done()
            } catch is CancellationError {
                // The user closed the sign-in page.
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

/// One mailbox: on or off, name, more addresses, check now, new password, remove.
struct MailAccountDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var confirmRemove = false
    @State private var newPassword = ""
    @State private var enteringPassword = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        let mail = app.mail
        if let account = mail.account(id) {
            Form {
                Section {
                    Toggle("Show on Home", isOn: Binding(get: { mail.account(id)?.isEnabled ?? false },
                                                        set: { value in mail.update(id) { $0.isEnabled = value } }))
                    TextField("Name", text: Binding(get: { mail.account(id)?.label ?? "" },
                                                    set: { value in mail.update(id) { $0.label = value } }))
                    TextField("More addresses of this mailbox", text: Binding(
                        get: { mail.account(id)?.aliases.joined(separator: ", ") ?? "" },
                        set: { value in
                            mail.update(id) {
                                $0.aliases = value.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
                                    .filter(MailProvider.isValidAddress)
                            }
                        }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.emailAddress)
                } footer: {
                    Text("Mail from these addresses counts as yours and is never listed.").sectionText()
                }
                Section {
                    InfoRow("Address", value: account.address)
                    InfoRow("Server", value: "\(account.host):\(account.port)")
                    if mail.canSend, account.providerID != MailProvider.custom.id {
                        InfoRow("Outgoing server", value: "\(account.outgoingServer.host):\(account.outgoingServer.port)")
                    }
                    InfoRow("Sign-in", value: account.auth == .oauth ? "Signed in with provider" : "Password in Keychain")
                    if let date = account.lastCheck {
                        InfoRow("Checked", value: date.formatted(date: .abbreviated, time: .shortened))
                    }
                    if let error = account.lastError {
                        Text(error).font(StandardFont.footnote).foregroundStyle(StandardColor.warning)
                        if account.auth == .oauth {
                            Text("If the sign-in expired, remove the mailbox and add it again.")
                                .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                        }
                    }
                    Button("Check now") { Task { await mail.check(id) } }
                        .disabled(mail.checking.contains(id) || !account.isEnabled)
                    if account.auth == .password {
                        Button("Enter new password") { enteringPassword = true }
                    }
                }
                if mail.canSend, account.providerID == MailProvider.custom.id {
                    OutgoingServerSection(id: id)
                }
                Section {
                    Button("Remove mailbox", role: .destructive) { confirmRemove = true }
                } footer: {
                    Text("Removes the mailbox from Life OS only. Your mail is not changed.").sectionText()
                }
            }
            .scrollContentBackground(.hidden)
            .standardScreen()
            .navigationTitle(account.displayName)
            .confirmationDialog("Remove “\(account.displayName)”?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    mail.remove(id)
                    dismiss()
                }
            } message: {
                Text("Life OS forgets its password or sign-in and stops showing its mail.")
            }
            .alert("New password", isPresented: $enteringPassword) {
                SecureField("Password", text: $newPassword)
                Button("Cancel", role: .cancel) { newPassword = "" }
                Button("Save") { savePassword() }
            } message: {
                Text("It is checked with the mail server before it is kept.")
            }
            .errorAlert($error)
        }
    }

    private func savePassword() {
        let password = newPassword
        newPassword = ""
        working = true
        Task {
            defer { working = false }
            do {
                try await app.mail.updatePassword(id, password: password)
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

/// The SMTP server of a mailbox added by hand: Life OS guesses it from the IMAP server
/// (imap.example.org → smtp.example.org, port 465); this changes it.
private struct OutgoingServerSection: View {
    @Environment(AppModel.self) private var app
    let id: UUID
    @State private var host = ""
    @State private var port = ""

    var body: some View {
        let account = app.mail.account(id)
        Section {
            TextField("Outgoing server, e.g. smtp.example.org", text: $host)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit(save)
            TextField("Port", text: $port)
                .keyboardType(.numberPad)
                .onSubmit(save)
            Button("Save outgoing server", action: save)
                .disabled(!isValid || (host == account?.outgoingServer.host && Int(port) == account?.outgoingServer.port))
        } header: {
            Text("Outgoing server").sectionText()
        } footer: {
            Text("Mail is sent only over encrypted connections: port 465 uses SSL/TLS, other ports STARTTLS. Sign-in is the same as for reading mail.")
                .sectionText()
        }
        .onAppear {
            guard let server = account?.outgoingServer else { return }
            host = server.host
            port = String(server.port)
        }
    }

    private var isValid: Bool {
        MailProvider.isValidHost(host) && Int(port).map { (1...65_535).contains($0) } == true
    }

    private func save() {
        guard isValid, let number = Int(port) else { return }
        let server = SMTPServer(host: host.trimmingCharacters(in: .whitespaces).lowercased(), port: number,
                                security: SMTPServer.security(forPort: number))
        app.mail.update(id) { $0.smtp = server }
    }
}
