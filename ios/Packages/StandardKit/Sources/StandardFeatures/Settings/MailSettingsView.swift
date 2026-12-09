import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import SwiftUI

/// Settings → Mail: the mailboxes STANDARD reads to show mail that waits for a reply.
struct MailSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var adding = false

    var body: some View {
        let mail = app.mail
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
                Text("STANDARD reads only the sender, subject and time of unanswered mail from the last two weeks, to show on Home what waits for your reply. It never sends, deletes or marks mail, never reads the message text, and none of it goes to Claude. Passwords and sign-ins stay in this device's Keychain.")
                    .sectionText()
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
                    Text("The sign-in page is the provider's own; STANDARD never sees your password.").sectionText()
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
                Section {
                    Button("Remove mailbox", role: .destructive) { confirmRemove = true }
                } footer: {
                    Text("Removes the mailbox from STANDARD only. Your mail is not changed.").sectionText()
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
                Text("STANDARD forgets its password or sign-in and stops showing its mail.")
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
