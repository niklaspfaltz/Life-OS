import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// The in-app assistant. Conversations run through the STANDARD server (which holds the
/// Anthropic API key); every tool call runs on this device under the permissions in
/// Settings → Claude, and changes are applied only as those permissions and the user allow.
struct AssistantView: View {
    @Environment(AppModel.self) private var app
    @State private var input = ""
    @FocusState private var inputFocused: Bool

    var body: some View {
        Group {
            if !app.backend.isConfigured {
                EmptyStateView(symbol: "sparkle", title: "Assistant not set up",
                               message: "This build has no STANDARD server address (StandardBackendURL), so Claude is not available. Everything else works offline.")
            } else if !app.account.isSignedIn {
                ScrollView {
                    VStack(spacing: StandardSpacing.l) {
                        EmptyStateView(symbol: "sparkle", title: "Sign in to use Claude",
                                       message: "Your account keeps conversations private to you. Claude only sees the modules you allow in Settings → Claude.")
                        AccountSignInView()
                    }
                    .padding(StandardSpacing.screenMargin)
                }
            } else if app.assistant.isAvailable == false {
                EmptyStateView(symbol: "sparkle", title: "Assistant unavailable",
                               message: "The STANDARD server has no Claude access configured, or it cannot be reached right now.",
                               actionTitle: "Try again") { Task { await app.assistant.checkAvailability() } }
            } else {
                chat
            }
        }
        .standardScreen()
        .navigationTitle("Assistant")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !app.assistant.messages.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New chat", systemImage: "square.and.pencil") { Task { await app.assistant.reset() } }
                        .disabled(app.assistant.isBusy)
                }
            }
        }
        .task(id: app.account.isSignedIn) { await app.assistant.checkAvailability() }
    }

    private var chat: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: StandardSpacing.m) {
                        if app.assistant.messages.isEmpty { intro }
                        ForEach(app.assistant.messages) { message in
                            MessageBubble(message: message).id(message.id)
                        }
                        ForEach(app.assistant.proposals) { proposal in
                            ProposalCard(title: proposal.summary, detail: proposal.reason, source: nil) { approve in
                                Task { await app.assistant.decide(proposal.id, approve: approve) }
                            }
                        }
                        if app.assistant.state == .sending {
                            HStack(spacing: StandardSpacing.xs) {
                                ProgressView()
                                Text("Thinking…").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                            }
                            .id("progress")
                        }
                        if case .failed(let message) = app.assistant.state {
                            Text(message).font(StandardFont.footnote).foregroundStyle(StandardColor.destructive)
                        }
                    }
                    .padding(StandardSpacing.screenMargin)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: app.assistant.messages.count) { _, _ in
                    if let last = app.assistant.messages.last?.id {
                        withAnimation { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
            Divider()
            HStack(alignment: .bottom, spacing: StandardSpacing.s) {
                TextField("Ask about your day, plan, tasks…", text: $input, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($inputFocused)
                    .padding(.horizontal, StandardSpacing.s)
                    .padding(.vertical, 10)
                    .background(StandardColor.surface, in: RoundedRectangle(cornerRadius: StandardRadius.medium))
                Button {
                    let text = input
                    input = ""
                    Task { await app.assistant.send(text) }
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 30))
                }
                .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || app.assistant.state == .sending
                          || app.assistant.state == .awaitingApproval)
                .accessibilityLabel("Send")
            }
            .padding(.horizontal, StandardSpacing.screenMargin)
            .padding(.vertical, StandardSpacing.s)
        }
    }

    private var intro: some View {
        let allowed = app.preferences.claudePermissions.enabledModules
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            Text("How can I help?").font(StandardFont.title)
            Text(allowed.isEmpty ? "Claude has no access to your data. Allow modules in Settings → Claude."
                                 : "Claude can see: \(allowed.map(\.title).joined(separator: ", ")).")
                .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            ForEach(["Plan my day around my meetings", "What did I get done this week?", "Add a task to call the bank tomorrow at 10"], id: \.self) { suggestion in
                Button(suggestion) { input = suggestion; inputFocused = true }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(.bottom, StandardSpacing.l)
    }
}

struct MessageBubble: View {
    let message: ChatMessage

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 48)
                Text(message.text)
                    .padding(StandardSpacing.s)
                    .foregroundStyle(StandardColor.background)
                    .background(StandardColor.charcoal, in: RoundedRectangle(cornerRadius: StandardRadius.large, style: .continuous))
            }
        case .assistant:
            VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                Text(LocalizedStringKey(message.text)).textSelection(.enabled)
                ForEach(message.activity, id: \.self) { line in
                    Label(line, systemImage: "sparkle").font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .notice:
            Text(message.text).font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

/// A change Claude wants to make, with Approve / Decline.
struct ProposalCard: View {
    let title: String
    let detail: String
    let source: String?
    let decide: (Bool) -> Void

    var body: some View {
        StandardCard {
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                Label("Claude wants to make a change", systemImage: "sparkle").font(StandardFont.caption).foregroundStyle(StandardColor.accent)
                Text(title).font(StandardFont.headline)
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

/// Everything waiting for the user's decision: deletion requests (from either channel) and
/// changes requested by external Claude clients.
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
                        ProposalCard(title: change.summary, detail: change.reason, source: change.clientName) { approve in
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
