import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Opening the link only fetches the request. The server address and identity always come from Life OS.
struct ClaudeConnectRequestView: View {
    let requestID: String
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var request: ConnectRequest?
    @State private var selection: [String: ModuleAccessLevel] = [:]
    @State private var sending = false
    @State private var answered: Bool?
    @State private var message: String?
    @State private var confirmOther = false
    @State private var loadedUser: String?

    private var permissions: ClaudePermissions { app.preferences.claudePermissions }

    var body: some View {
        NavigationStack {
            Form {
                if let answered {
                    Section {
                        Label(answered ? "Access approved" : "Connection declined",
                              systemImage: answered ? "checkmark.circle" : "xmark.circle")
                        Text(answered ? "Return to the browser where you started to finish connecting."
                                      : "No access was granted. You can return to Claude.")
                        Button("Done") { dismiss() }
                    }
                } else if !app.account.isSignedIn {
                    Section {
                        Text("Sign in to your Life OS server first, then return here.")
                        NavigationLink("Claude apps") { ClaudeConnectionsView() }
                    }
                } else if let request {
                    review(request)
                } else if message == nil {
                    ProgressView("Looking up the connection…")
                }
                if let message {
                    Section {
                        Text(message).foregroundStyle(StandardColor.warning)
                        if request == nil {
                            Button("Try again") { Task { await load() } }
                        }
                    }
                }
            }
            .standardScreen()
            .disabled(sending)
            .navigationTitle("Connect Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.disabled(sending)
                }
            }
            .interactiveDismissDisabled(sending)
            .task(id: app.account.status) {
                guard answered == nil else { return }
                request = nil
                selection = [:]
                loadedUser = nil
                message = nil
                await load()
            }
            // Turned on in Claude apps while this was open: start from what may be shared now.
            .onChange(of: permissions.externalAccessEnabled) { _, enabled in
                if enabled, selection.isEmpty, let request {
                    selection = request.initialSelection(in: permissions)
                }
            }
        }
    }

    @ViewBuilder private func review(_ request: ConnectRequest) -> some View {
        let scopes = request.scopes(for: selection, in: permissions)
        Section {
            Text(verbatim: request.clientName).font(.headline)
            VStack(alignment: .leading, spacing: 4) {
                Text("Returns to").font(.caption).foregroundStyle(StandardColor.textSecondary)
                Text(verbatim: request.returnHost).font(.body.monospaced()).textSelection(.enabled)
            }
            if !request.isClaude {
                Label("This address is outside claude.ai and claude.com. Anyone can choose the name above.",
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(StandardColor.warning)
            }
        } footer: {
            Text("Only approve a connection you started. Expires at \(request.expiresAt.formatted(date: .omitted, time: .shortened)).")
                .sectionText()
        }

        if permissions.externalAccessEnabled {
            Section {
                ForEach(request.modules) { item in
                    permissionRow(item)
                }
            } header: {
                Text("Choose what to share").sectionText()
            } footer: {
                Text("Health, Journal and Mail start off. Read & write includes reading, adding and editing. Deletions still need your approval. Settings → Claude limits access for all connections.")
                    .sectionText()
            }
        } else {
            Section {
                Text("External access is off. Review your sharing settings before allowing this connection.")
                NavigationLink("Claude apps") { ClaudeConnectionsView() }
            }
        }

        Section {
            Button("Allow selected access") {
                if request.isClaude { Task { await answer(request, allow: true) } }
                else { confirmOther = true }
            }
            .disabled(scopes.isEmpty)
            .confirmationDialog("Allow access through \(request.returnHost)?", isPresented: $confirmOther,
                                titleVisibility: .visible) {
                Button("Allow selected access") { Task { await answer(request, allow: true) } }
            } message: {
                Text("Continue only if you recognise and trust this address.")
            }
            Button("Decline", role: .destructive) { Task { await answer(request, allow: false) } }
            if sending { ProgressView("Sending your decision…") }
        }
    }

    @ViewBuilder private func permissionRow(_ item: ConnectRequest.Module) -> some View {
        let choices = item.choices(in: permissions)
        let name = AIModule(rawValue: item.module)?.title ?? item.title
        if choices.count > 1 {
            Picker(selection: Binding<ModuleAccessLevel>(
                get: {
                    let value = selection[item.id] ?? .off
                    return choices.contains(value) ? value : .off
                },
                set: { selection[item.id] = $0 }
            )) {
                ForEach(choices, id: \.self) { level in Text(level.title).tag(level) }
            } label: {
                if item.sensitive {
                    Label(name, systemImage: "lock")
                } else {
                    Text(name)
                }
            }
            .pickerStyle(.menu)
        } else {
            InfoRow(name, value: "Unavailable")
        }
    }

    @MainActor private func load() async {
        guard app.account.isSignedIn else { return }
        message = nil
        do {
            let user = app.backend.currentSession?.userId
            let value = try await app.backend.connectRequest(requestID)
            guard !Task.isCancelled, user == app.backend.currentSession?.userId else { return }
            guard value.id == requestID, Set(value.modules.map(\.id)).count == value.modules.count else {
                throw BackendError.invalidResponse
            }
            loadedUser = user
            request = value
            selection = value.initialSelection(in: permissions)
        } catch {
            if !Task.isCancelled { show(error) }
        }
    }

    @MainActor private func answer(_ request: ConnectRequest, allow: Bool) async {
        guard !sending, answered == nil else { return }
        guard let loadedUser, app.backend.currentSession?.userId == loadedUser else {
            message = "Your account changed. Close this page and open the link again."
            return
        }
        let scopes = request.scopes(for: selection, in: permissions)
        guard !allow || !scopes.isEmpty else { return }
        sending = true
        message = nil
        defer { sending = false }
        do {
            try await app.backend.answerConnectRequest(requestID, allow: allow, scopes: scopes)
            answered = allow
        } catch {
            show(error)
        }
    }

    @MainActor private func show(_ error: Error) {
        if let backend = error as? BackendError, case .http(404, _, _) = backend {
            request = nil
            message = "This request has expired, was answered or is for another server. Start again from Claude."
        } else {
            message = error.localizedDescription
        }
    }
}
