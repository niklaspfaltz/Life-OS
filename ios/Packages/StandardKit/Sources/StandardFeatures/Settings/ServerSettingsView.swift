import StandardCore
import StandardDesign
import StandardIntegrations
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: Server address

/// Settings → Account → Server: the STANDARD server that Claude connects through, for example
/// one deployed on Vercel. Replaces the address built into the app.
struct ServerSettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var message: String?
    @State private var confirmSwitch = false

    var body: some View {
        Form {
            Section {
                TextField("https://your-server.vercel.app", text: $address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(connect)
                    .accessibilityLabel("Server address")
                Button("Connect", action: connect)
                    .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || app.account.isWorking)
                if app.account.isWorking {
                    ProgressView()
                }
            } header: {
                Text("Server address")
                    .sectionText()
            } footer: {
                Text("The address of your own STANDARD server. Claude connects to it, and it keeps the encrypted copy of what you share with Claude. You can also paste the address that ends in /mcp.")
                    .sectionText()
            }

            if let message {
                Section {
                    Text(message)
                        .font(StandardFont.footnote)
                        .foregroundStyle(StandardColor.warning)
                }
            }

            if app.account.usesCustomServer && app.account.hasBuiltInServer {
                Section {
                    Button("Use the built-in server") {
                        Task {
                            await app.account.useBuiltInServer()
                            dismiss()
                        }
                    }
                } footer: {
                    Text("Goes back to the server this version of STANDARD was built with.")
                        .sectionText()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Server")
        .onAppear {
            if address.isEmpty { address = app.account.serverURL?.absoluteString ?? "" }
        }
        .confirmationDialog("Switch to another server?", isPresented: $confirmSwitch, titleVisibility: .visible) {
            Button("Switch server", role: .destructive) { Task { await switchServer() } }
        } message: {
            Text("This device signs out of the current server. What you shared with Claude stays on that server until you delete the account there. Claude apps on the new server see nothing until you allow them again.")
        }
    }

    private func connect() {
        let entered = ServerAddress.normalize(address)
        if app.account.isSignedIn, let entered, entered != app.account.serverURL {
            confirmSwitch = true
        } else {
            Task { await switchServer() }
        }
    }

    private func switchServer() async {
        message = await app.account.connect(to: address)
        if message == nil { dismiss() }
    }
}

// MARK: Account key

/// Settings → Account → Account key (personal servers): shows the owner's key and replaces it.
struct AccountKeyView: View {
    @Environment(AppModel.self) private var app
    @State private var revealed = false
    @State private var copied = false
    @State private var confirmRenew = false

    var body: some View {
        Form {
            Section {
                if let key = app.account.savedAccountKey {
                    if revealed {
                        AccountKeyText(key: key)
                    } else {
                        Button("Show account key") { revealed = true }
                    }
                    Button(copied ? "Copied" : "Copy account key") {
                        SensitivePasteboard.copy(key)
                        copied = true
                    }
                } else {
                    Text("This device has no copy of the account key. Create a new one to see it here.")
                        .foregroundStyle(StandardColor.textSecondary)
                }
            } footer: {
                Text("The account key signs you in to your server on another iPhone or iPad, or here after signing out. Keep it somewhere safe, such as your password manager. Anyone with the key can see what you share with Claude.")
                    .sectionText()
            }

            Section {
                Button("Create a new account key", role: .destructive) { confirmRenew = true }
                    .disabled(app.account.isWorking)
            } footer: {
                Text("The current key stops working. Devices that are signed in stay signed in.")
                    .sectionText()
            }

            if let error = app.account.lastError {
                Section {
                    Text(error).font(StandardFont.footnote).foregroundStyle(StandardColor.warning)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Account key")
        .confirmationDialog("Create a new account key?", isPresented: $confirmRenew, titleVisibility: .visible) {
            Button("Create new key", role: .destructive) {
                Task {
                    // The new key is saved on this device and shown here.
                    if await app.account.renewAccountKey() != nil {
                        revealed = true
                        copied = false
                    }
                }
            }
        } message: {
            Text("The current key stops working right away.")
        }
    }
}

/// The key in large, easy-to-copy type.
struct AccountKeyText: View {
    let key: String

    var body: some View {
        Text(AccountKey.formatted(key))
            .font(.system(.title3, design: .monospaced).weight(.semibold))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, StandardSpacing.xs)
            .accessibilityLabel("Account key \(AccountKey.formatted(key).map { String($0) }.joined(separator: " "))")
    }
}

/// Shown once after this device set up the server.
struct AccountKeySheet: View {
    @Environment(AppModel.self) private var app
    let key: String
    @State private var copied = false
    @State private var saved = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AccountKeyText(key: key)
                    Button(copied ? "Copied" : "Copy account key") {
                        SensitivePasteboard.copy(key)
                        copied = true
                    }
                } header: {
                    Text("Your account key")
                        .sectionText()
                } footer: {
                    Text("You need this key to sign in to your server on another device, or here after signing out. Save it in your password manager or write it down now. It is also kept on this device (Settings → Account → Account key).")
                        .sectionText()
                }
                Section {
                    Toggle("I saved my account key", isOn: $saved)
                }
            }
            .scrollContentBackground(.hidden)
            .standardScreen()
            .navigationTitle("Server set up")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { app.account.newAccountKey = nil }
                        .disabled(!saved)
                }
            }
        }
        .interactiveDismissDisabled(!saved)
    }
}

extension View {
    /// Presents the account key once after this device set up the server, until the user confirms it is saved.
    @MainActor func accountKeyReveal(_ app: AppModel) -> some View {
        sheet(item: Binding(
            get: { app.account.newAccountKey.map(RevealedKey.init) },
            set: { if $0 == nil { app.account.newAccountKey = nil } }
        )) { revealed in
            AccountKeySheet(key: revealed.key)
        }
    }
}

private struct RevealedKey: Identifiable {
    let key: String
    var id: String { key }
}

/// Copies a secret for a short time and only to this device (not to other devices via Universal Clipboard).
@MainActor
enum SensitivePasteboard {
    static func copy(_ text: String) {
        UIPasteboard.general.setItems([[UTType.plainText.identifier: text]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
    }
}
