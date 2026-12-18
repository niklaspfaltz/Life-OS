import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations
import SwiftUI
import UIKit

extension ModuleAccessLevel {
    var title: String {
        switch self {
        case .off: "Off"
        case .readOnly: "Read only"
        case .readWrite: "Read & write"
        }
    }
}

/// What Claude may use. Changes are sent to the server right away so it can enforce them
/// (narrowing access purges the shared data there).
struct ClaudeSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var sensitiveRequest: SensitiveRequest?
    @State private var confirmHealth = false
    @State private var pushTask: Task<Void, Never>?
    @State private var pushMessage: String?

    struct SensitiveRequest: Identifiable {
        var module: AIModule
        var level: ModuleAccessLevel
        var id: String { module.rawValue }
    }

    var body: some View {
        @Bindable var preferences = app.preferences
        Form {
            if let catalogError = app.catalogError {
                Section {
                    Text(catalogError).font(StandardFont.footnote).foregroundStyle(StandardColor.warning)
                }
            }

            Section {
                ForEach(AIModule.allCases) { module in
                    moduleRow(module)
                }
            } header: {
                Text("What Claude may use")
                    .sectionText()
            } footer: {
                Text("Read only: Claude can look but not change anything. Read & write: Claude can add and edit. Deleting, and changes to the look, the layout or your own modules, always wait for your approval. Journal and Mail are off until you turn them on.")
                    .sectionText()
            }

            Section {
                Toggle("Share Health data with Claude", isOn: healthBinding)
            } header: {
                Text("Health")
                    .sectionText()
            } footer: {
                Text("Off by default. When on, the Health summaries Life OS reads (sleep, activity, heart rate, workouts) are sent to Claude through the Life OS server whenever Claude needs them.")
                    .sectionText()
            }

            Section {
                NavigationLink {
                    ClaudeConnectionsView()
                } label: {
                    InfoRow("Claude apps", value: preferences.claudePermissions.externalAccessEnabled ? "On" : "Off")
                }
                NavigationLink("Activity log") { ClaudeActivityView() }
            } footer: {
                Group {
                    if let pushMessage { Text(pushMessage) }
                }
                .sectionText()
            }

            Section {
                Button("Turn off all access", role: .destructive) {
                    var permissions = ClaudePermissions.none
                    permissions.externalAccessEnabled = preferences.claudePermissions.externalAccessEnabled
                    preferences.claudePermissions = permissions
                }
            } footer: {
                Text("Claude keeps no access to any module. Connected Claude apps stay connected but see nothing; disconnect them in Claude apps.")
                    .sectionText()
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Claude")
        .onChange(of: app.preferences.claudePermissions) { schedulePush() }
        .alert(item: $sensitiveRequest) { request in
            Alert(title: Text("Let Claude use your \(request.module.title)?"),
                  message: Text(Self.sensitiveMessage(request)),
                  primaryButton: .default(Text("Allow")) { app.preferences.claudePermissions.setLevel(request.level, for: request.module) },
                  secondaryButton: .cancel())
        }
        .alert("Share Health data with Claude?", isPresented: $confirmHealth) {
            Button("Share") {
                app.preferences.claudePermissions.healthDataAuthorized = true
                if app.preferences.claudePermissions.modules[.health] ?? .off == .off {
                    app.preferences.claudePermissions.setLevel(.readOnly, for: .health)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Health data is sensitive. When you allow this, sleep, activity, heart rate and workout summaries leave this device and are processed by Claude (Anthropic) through the Life OS server. You can turn this off at any time.")
        }
    }

    @ViewBuilder
    private func moduleRow(_ module: AIModule) -> some View {
        let permissions = app.preferences.claudePermissions
        let levels: [ModuleAccessLevel] = module == .health ? [.off, .readOnly] : ModuleAccessLevel.allCases
        Picker(selection: binding(for: module)) {
            ForEach(levels, id: \.self) { Text($0.title).tag($0) }
        } label: {
            Label {
                Text(module.title)
            } icon: {
                Image(systemName: module.isSensitive ? "lock" : "circle.grid.2x2")
                    .foregroundStyle(module.isSensitive ? StandardColor.warning : StandardColor.accent)
            }
        }
        .disabled(module == .health && !permissions.healthDataAuthorized)
    }

    private static func sensitiveMessage(_ request: SensitiveRequest) -> String {
        if request.module == .mail {
            return "Claude will see who wrote to you, the subject and when, for mail that waits for your reply, and your mailboxes — never what a mail says. "
                + (request.level == .readWrite ? "It can write drafts for you to check; only you can send them. " : "")
                + "This is sent to Claude through the Life OS server when Claude needs it."
        }
        return "\(request.module.title) entries are private. Claude will be able to \(request.level == .readWrite ? "read and write" : "read") them, and they are sent to Claude through the Life OS server when Claude needs them."
    }

    private func binding(for module: AIModule) -> Binding<ModuleAccessLevel> {
        Binding {
            app.preferences.claudePermissions.level(for: module)
        } set: { level in
            let current = app.preferences.claudePermissions.level(for: module)
            if module == .journal || module == .mail, current == .off, level != .off {
                sensitiveRequest = SensitiveRequest(module: module, level: level)
            } else {
                app.preferences.claudePermissions.setLevel(level, for: module)
            }
        }
    }

    private var healthBinding: Binding<Bool> {
        Binding {
            app.preferences.claudePermissions.healthDataAuthorized
        } set: { allowed in
            if allowed {
                confirmHealth = true
            } else {
                app.preferences.claudePermissions.healthDataAuthorized = false
                app.preferences.claudePermissions.setLevel(.off, for: .health)
            }
        }
    }

    /// Sends the permissions to the server shortly after the last change.
    private func schedulePush() {
        pushTask?.cancel()
        guard app.account.isSignedIn else { return }
        pushTask = Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            do {
                try await app.bridge.pushPermissions()
                pushMessage = nil
                if app.bridge.isActive { await app.bridge.sync(full: true) }
            } catch {
                pushMessage = "Could not reach the Life OS server. Your choice applies on this device now and is sent to the server with the next sync."
            }
        }
    }
}

// MARK: Claude apps (remote MCP)

struct ClaudeConnectionsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var pairing: PairingCode?
    @State private var clients: [ConnectedClient] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var revoking: ConnectedClient?
    @State private var confirmDisconnect = false
    @State private var copied = false

    var body: some View {
        @Bindable var preferences = app.preferences
        Form {
            if app.account.status == .notConfigured {
                Section {
                    NavigationLink("Connect a server") { ServerSettingsView() }
                } footer: {
                    Text("Claude apps reach Life OS through your own server, for example one deployed free on Vercel. Enter its address, then sign in here.")
                        .sectionText()
                }
            } else if !app.account.isSignedIn {
                Section {
                    AccountSignInView().listRowBackground(Color.clear)
                } footer: {
                    Text(app.account.options?.owner?.isOpen == true
                         ? "Create an account or sign in to connect Claude apps."
                         : "Sign in to connect Claude apps.")
                        .sectionText()
                }
            } else {
                Section {
                    Toggle("Allow Claude apps", isOn: externalBinding)
                    if preferences.claudePermissions.externalAccessEnabled {
                        Toggle("This device answers Claude", isOn: $preferences.handlesClaudeRequests)
                            .onChange(of: preferences.handlesClaudeRequests) {
                                Task {
                                    await app.bridge.sync(full: true)
                                    await app.bridge.refreshStatus()
                                }
                            }
                    }
                } footer: {
                    Text("Claude on the web, desktop or phone connects through the Life OS server and sees only the modules you allow. The server keeps an encrypted copy of that data so Claude can read it while this device is offline. Changes Claude makes are applied on this device: right away when the server can wake it, otherwise when Life OS next opens. Turn on “This device answers Claude” on one device only.")
                        .sectionText()
                }

                if preferences.claudePermissions.externalAccessEnabled {
                    connectSection
                    clientsSection
                    syncSection
                    Section {
                        Button("Disconnect all Claude apps", role: .destructive) { confirmDisconnect = true }
                    } footer: {
                        Text("Revokes every connected app, deletes the data shared with Claude from the server and declines changes that are still waiting.")
                            .sectionText()
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Claude apps")
        .accountKeyReveal(app)
        .task(id: app.account.status) { await load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
        }
        .refreshable { await load() }
        .confirmationDialog("Disconnect all Claude apps?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                Task {
                    do {
                        try await app.bridge.disconnectAll()
                        clients = []
                        pairing = nil
                    } catch {
                        self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    }
                }
            }
        }
        .confirmationDialog("Disconnect \(revoking?.clientName ?? "this app")?", isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                            titleVisibility: .visible, presenting: revoking) { client in
            Button("Disconnect", role: .destructive) {
                Task {
                    do {
                        try await app.backend.revokeClient(client.id)
                        clients.removeAll { $0.id == client.id }
                    } catch {
                        self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    }
                }
            }
        } message: { _ in
            Text("The app loses access immediately. You can connect it again from Claude.")
        }
        .errorAlert($error)
    }

    @ViewBuilder private var connectSection: some View {
        Section {
            if let url = app.backend.mcpServerURL {
                Text(url.absoluteString)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                Button(copied ? "Copied" : "Copy address") {
                    UIPasteboard.general.string = url.absoluteString
                    copied = true
                }
            }
        } header: {
            Text("1 · Add Life OS to Claude")
                .sectionText()
        } footer: {
            Text("In Claude, open Settings → Connectors → Add custom connector, name it Life OS and paste this address.")
                .sectionText()
        }

        Section {
            Label("On the approval page, tap Allow in Life OS or scan the QR code with your iPhone camera.", systemImage: "qrcode.viewfinder")
            Text("Review the return address and permissions, then return to Claude. Only approve a connection you started.")
                .font(StandardFont.footnote)
                .foregroundStyle(StandardColor.textSecondary)
            if let pairing, pairing.expiresAt > Date() {
                Text(pairing.code)
                    .font(StandardFont.metric)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .center)
                Text("Valid until \(pairing.expiresAt.formatted(date: .omitted, time: .shortened)). It works once.")
                    .font(StandardFont.footnote)
                    .foregroundStyle(StandardColor.textSecondary)
            }
            Button(pairing == nil ? "Create pairing code" : "Create a new code") {
                Task {
                    do {
                        pairing = try await app.backend.createPairingCode()
                    } catch {
                        self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    }
                }
            }
        } header: {
            Text("2 · Approve in Life OS")
                .sectionText()
        } footer: {
            Text("If the link does not open, create a code here and choose “Use a pairing code instead” on the approval page.")
                .sectionText()
        }

        Section {
            NavigationLink {
                ClaudeRoutineView()
            } label: {
                InfoRow("Automatic routine", value: routineState)
            }
            .accessibilityIdentifier("claude.routine")
        } header: {
            Text("3 · Let Claude check in twice a day")
                .sectionText()
        } footer: {
            Text("In the morning and in the evening your Claude can plan your day, draft replies to mail and rate your free time on its own. You approve and send.")
                .sectionText()
        }
    }

    private var routineState: String {
        let routine = app.preferences.claudeRoutine
        guard routine.copiedMessage != nil else { return "Not set up" }
        return routine.copiedMessageIsCurrent(timeZone: .current) ? "Copied" : "Changed"
    }

    @ViewBuilder private var clientsSection: some View {
        Section {
            if !loaded {
                ProgressView()
            } else if clients.isEmpty {
                Text("No Claude app is connected.").foregroundStyle(StandardColor.textSecondary)
            } else {
                ForEach(clients) { client in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(client.clientName).font(StandardFont.body)
                        Text(clientDetail(client)).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                    }
                    .swipeActions {
                        Button("Disconnect", role: .destructive) { revoking = client }
                    }
                    .contextMenu {
                        Button("Disconnect", role: .destructive) { revoking = client }
                    }
                }
            }
        } header: { Text("Connected apps").sectionText() }
    }

    private func pushSummary(_ status: BridgeStatus) -> String {
        switch (status.pushEnabled ?? false, status.pushRegistered ?? false) {
        case (true, true): "On"
        case (true, false): "Waiting for this device"
        case (false, _): "Off · applied when Life OS opens"
        }
    }

    @ViewBuilder private var syncSection: some View {
        Section {
            InfoRow("Last sync", value: app.bridge.lastSync.map { DayText.relative($0) } ?? "Not yet")
            if let status = app.bridge.status {
                InfoRow("Shared records", value: "\(status.mirroredRecords.values.reduce(0, +))")
                InfoRow("Waiting requests", value: "\(status.openCommands)")
                if app.preferences.handlesClaudeRequests && app.capabilities.push {
                    InfoRow("Instant delivery", value: pushSummary(status))
                }
            }
            if !app.preferences.handlesClaudeRequests {
                Text("Another device answers Claude's requests. Turn on “This device answers Claude” to use this one instead.")
                    .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            }
            if let message = app.bridge.lastError {
                Text(message).font(StandardFont.footnote).foregroundStyle(StandardColor.warning)
            }
            Button("Sync now") {
                Task {
                    await app.bridge.sync(full: true)
                    await app.bridge.refreshStatus()
                }
            }
            .disabled(!app.bridge.isActive || app.bridge.isSyncing)
        } header: {
            Text("Sync")
                .sectionText()
        }
    }

    private var externalBinding: Binding<Bool> {
        Binding {
            app.preferences.claudePermissions.externalAccessEnabled
        } set: { enabled in
            if enabled {
                Task {
                    await app.bridge.enableExternalAccess()
                    await load()
                }
            } else {
                confirmDisconnect = true
            }
        }
    }

    private func clientDetail(_ client: ConnectedClient) -> String {
        var parts = ["Connected \(DayText.relative(client.createdAt))"]
        if let used = client.lastUsedAt { parts.append("last used \(DayText.relative(used))") }
        let writes = client.scopes.contains { $0.hasSuffix(":write") }
        parts.append(writes ? "can read and write" : "read only")
        return parts.joined(separator: " · ")
    }

    private func load() async {
        guard app.account.isSignedIn else { return }
        do {
            clients = try await app.backend.connectedClients()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        loaded = true
        await app.bridge.refreshStatus()
    }
}

// MARK: Activity log

struct ClaudeActivityView: View {
    enum Scope: String, CaseIterable, Identifiable {
        case device = "This device"
        case server = "Server"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var app
    @State private var scope: Scope = .device
    @State private var serverEntries: [ServerAuditEntry] = []
    @State private var serverLoaded = false
    @State private var serverError: String?
    @State private var confirmClear = false
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        List {
            SegmentedPicker("Log", selection: $scope, options: Scope.allCases.map { ($0, $0.rawValue) })
                .listRowBackground(Color.clear)

            switch scope {
            case .device: deviceLog
            case .server: serverLog
            }
        }
        .scrollContentBackground(.hidden)
        .standardScreen()
        .navigationTitle("Claude activity")
        .toolbar {
            if scope == .device {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear") { confirmClear = true }
                }
            }
        }
        .task(id: scope) {
            guard scope == .server, app.account.isSignedIn else { return }
            do {
                serverEntries = try await app.backend.serverAudit(limit: 200)
                serverError = nil
            } catch {
                serverError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            serverLoaded = true
        }
        .confirmationDialog("Clear this device's Claude log?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear log", role: .destructive) {
                perform($error) { try app.store.claude.clearLogs() }
            }
        } message: {
            Text("The server keeps its own log until you delete your account.")
        }
        .errorAlert($error)
    }

    @ViewBuilder private var deviceLog: some View {
        let logs = app.store.claude.recentLogs(limit: 300)
        if logs.isEmpty {
            EmptyStateView(symbol: "list.bullet.rectangle", title: "No activity",
                           message: "Everything Claude reads or changes on this device is listed here.")
                .listRowBackground(Color.clear)
        } else {
            ForEach(logs, id: \.id) { entry in
                HStack(alignment: .top, spacing: StandardSpacing.s) {
                    Image(systemName: entry.status.symbol)
                        .foregroundStyle(entry.status.tint)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.summary.isEmpty ? entry.toolName : entry.summary).font(StandardFont.body)
                        Text("\(entry.status.title) · \(entry.clientName) · \(DayText.relative(entry.timestamp))")
                            .font(StandardFont.caption)
                            .foregroundStyle(StandardColor.textSecondary)
                    }
                }
            }
        }
    }

    @ViewBuilder private var serverLog: some View {
        if !app.account.isSignedIn {
            Text("Sign in to see the server's log.").foregroundStyle(StandardColor.textSecondary)
        } else if let serverError {
            Text(serverError).font(StandardFont.footnote).foregroundStyle(StandardColor.warning)
        } else if !serverLoaded {
            ProgressView()
        } else if serverEntries.isEmpty {
            Text("No server activity yet.").foregroundStyle(StandardColor.textSecondary)
        } else {
            ForEach(serverEntries) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.toolName ?? entry.channel).font(StandardFont.body)
                    Text([entry.outcome, entry.clientName, DayText.relative(entry.at)].compactMap { $0 }.joined(separator: " · "))
                        .font(StandardFont.caption)
                        .foregroundStyle(StandardColor.textSecondary)
                    if let detail = entry.detail, !detail.isEmpty {
                        Text(detail).font(StandardFont.caption).foregroundStyle(StandardColor.textTertiary)
                    }
                }
            }
        }
    }
}

extension AIActionLog.Status {
    var title: String {
        switch self {
        case .read: "Read"
        case .executed: "Applied"
        case .proposed: "Proposed"
        case .approved: "Approved"
        case .rejected: "Declined"
        case .failed: "Failed"
        case .pendingDeletion: "Waiting for your approval"
        case .denied: "Blocked"
        }
    }

    var symbol: String {
        switch self {
        case .read: "eye"
        case .executed, .approved: "checkmark.circle"
        case .proposed, .pendingDeletion: "clock"
        case .rejected: "xmark.circle"
        case .failed, .denied: "exclamationmark.triangle"
        }
    }

    var tint: Color {
        switch self {
        case .read: StandardColor.informative
        case .executed, .approved: StandardColor.positive
        case .proposed, .pendingDeletion: StandardColor.accent
        case .rejected: StandardColor.textSecondary
        case .failed, .denied: StandardColor.warning
        }
    }
}
