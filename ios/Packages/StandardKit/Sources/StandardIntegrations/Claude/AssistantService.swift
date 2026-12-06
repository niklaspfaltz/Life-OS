import Foundation
import Observation
import StandardCore
import StandardData

public struct ChatMessage: Identifiable, Hashable, Sendable {
    public enum Role: String, Sendable { case user, assistant, notice }
    public var id = UUID()
    public var role: Role
    public var text: String
    /// Short lines like "Read Tasks", "Created task “Book train”".
    public var activity: [String] = []
    public var date = Date()
}

/// The in-app assistant (docs/ARCHITECTURE.md §6.2). The conversation and the Anthropic API
/// key live on the STANDARD backend; tools run here, on the device, after the same checks
/// as every other Claude access.
@MainActor
@Observable
public final class AssistantService {
    public enum State: Equatable, Sendable {
        case idle, sending, awaitingApproval
        case failed(String)
    }

    public private(set) var messages: [ChatMessage] = []
    public private(set) var state: State = .idle
    /// Changes waiting for the user's decision in the current round.
    public private(set) var proposals: [ProposedChange] = []
    public private(set) var isAvailable: Bool?

    @ObservationIgnored private let backend: BackendClient
    @ObservationIgnored private let runner: ClaudeToolRunner
    @ObservationIgnored private let store: DataStore
    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let external: ExternalDataLoader
    @ObservationIgnored private var conversationID: String?
    @ObservationIgnored private var permissionsAtStart: ClaudePermissions?
    @ObservationIgnored private var pendingResults: [AssistantToolResult] = []
    @ObservationIgnored private var decided: [String: AssistantToolResult] = [:]
    @ObservationIgnored private var rounds = 0
    @ObservationIgnored private var cachedRecords: [BridgeRecord]?

    public static let maxToolRounds = 10

    public init(backend: BackendClient, runner: ClaudeToolRunner, store: DataStore, preferences: PreferencesStore,
                external: ExternalDataLoader) {
        self.backend = backend
        self.runner = runner
        self.store = store
        self.preferences = preferences
        self.external = external
    }

    public var isBusy: Bool { state == .sending }

    public func checkAvailability() async {
        guard backend.isConfigured, backend.currentSession != nil else {
            isAvailable = false
            return
        }
        isAvailable = (try? await backend.assistantAvailable()) ?? false
    }

    public func send(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, state != .sending, state != .awaitingApproval else { return }
        messages.append(ChatMessage(role: .user, text: trimmed))
        state = .sending
        rounds = 0
        do {
            let id = try await ensureConversation()
            let context = AssistantContext(now: Date(), timeZone: store.planner.calendar.timeZone, locale: .current)
            let response = try await backend.sendTurn(.user(text: trimmed, context: context), conversationID: id)
            await process(response)
        } catch {
            fail(error)
        }
    }

    /// The user approved or declined a proposed change.
    public func decide(_ proposalID: String, approve: Bool) async {
        guard let change = proposals.first(where: { $0.id == proposalID }) else { return }
        proposals.removeAll { $0.id == proposalID }
        if approve {
            let (value, isError) = runner.applyApproved(change, channel: .inApp)
            decided[change.id] = AssistantToolResult(toolUseId: change.id, content: value.jsonString(), isError: isError ? true : nil)
            appendActivity(isError ? "Could not apply: \(change.summary)" : "Applied: \(change.summary)")
        } else {
            decided[change.id] = AssistantToolResult(toolUseId: change.id, content: runner.reject(change).jsonString())
            appendActivity("Declined: \(change.summary)")
        }
        guard proposals.isEmpty, let id = conversationID else { return }
        let results = pendingResults + decided.values.sorted { $0.toolUseId < $1.toolUseId }
        pendingResults = []
        decided = [:]
        state = .sending
        do {
            let response = try await backend.sendTurn(.toolResults(results), conversationID: id)
            await process(response)
        } catch {
            fail(error)
        }
    }

    /// Starts a new conversation (the old one is deleted on the server).
    public func reset() async {
        if let id = conversationID { try? await backend.deleteConversation(id) }
        conversationID = nil
        permissionsAtStart = nil
        messages = []
        proposals = []
        pendingResults = []
        decided = [:]
        state = .idle
    }

    // MARK: Private

    private func ensureConversation() async throws -> String {
        let permissions = preferences.claudePermissions
        if let id = conversationID, permissionsAtStart == permissions { return id }
        if let id = conversationID { try? await backend.deleteConversation(id) }
        // The server freezes the tool set per conversation from the permissions it knows.
        _ = try await backend.updatePermissions(permissions)
        let info = try await backend.createConversation()
        conversationID = info.id
        permissionsAtStart = permissions
        return info.id
    }

    private func process(_ response: AssistantTurnResponse) async {
        var current = response
        while true {
            let text = current.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { messages.append(ChatMessage(role: .assistant, text: text)) }
            switch current.stopReason {
            case "refusal":
                messages.append(ChatMessage(role: .notice, text: "Claude declined to help with this request."))
            case "max_tokens":
                messages.append(ChatMessage(role: .notice, text: "The answer was cut off because it was too long."))
            default:
                if current.truncated { messages.append(ChatMessage(role: .notice, text: "Earlier messages were shortened to fit.")) }
            }
            guard current.needsToolResults else {
                state = .idle
                cachedRecords = nil
                return
            }
            rounds += 1
            guard rounds <= Self.maxToolRounds else {
                messages.append(ChatMessage(role: .notice, text: "Stopped after too many steps. Ask again to continue."))
                state = .idle
                return
            }
            var results: [AssistantToolResult] = []
            var waiting: [ProposedChange] = []
            for call in current.toolCalls {
                if let error = call.validationError {
                    results.append(.error(call.id, error))
                    continue
                }
                let resolution = await runner.handle(toolUseID: call.id, toolName: call.name, arguments: call.input, channel: .inApp,
                                                     clientName: "STANDARD Assistant") { [weak self] in
                    await self?.readRecords() ?? []
                }
                switch resolution {
                case .result(let value, let isError):
                    results.append(AssistantToolResult(toolUseId: call.id, content: value.jsonString(), isError: isError ? true : nil))
                    if !isError, let line = activityLine(for: call, value: value) { appendActivity(line) }
                case .needsApproval(let change):
                    waiting.append(change)
                }
            }
            if !waiting.isEmpty {
                pendingResults = results
                proposals = waiting
                state = .awaitingApproval
                return
            }
            guard let id = conversationID else { return }
            do {
                current = try await backend.sendTurn(.toolResults(results), conversationID: id)
                cachedRecords = nil
            } catch {
                fail(error)
                return
            }
        }
    }

    private func readRecords() async -> [BridgeRecord] {
        if let cachedRecords { return cachedRecords }
        let permissions = preferences.claudePermissions
        let modules = Set(permissions.enabledModules)
        let includeHealth = permissions.healthDataAuthorized && modules.contains(.health)
        let data = await external.load(eventWindow: modules.contains(.calendar) ? store.exporter.eventWindow(now: Date()) : nil,
                                       includeHealth: includeHealth)
        let records = store.exporter.records(for: modules, external: data, includeHealth: includeHealth)
        cachedRecords = records
        return records
    }

    private func activityLine(for call: AssistantToolCall, value: JSONValue) -> String? {
        if call.access == .read { return "Looked at \(call.module?.title ?? "your data")" }
        if value["status"]?.stringValue == "pending_user_approval" { return "Asked to delete an item — see Claude requests" }
        if value["status"]?.stringValue == "applied" { return "Changed \(call.module?.title ?? "data")" }
        return nil
    }

    private func appendActivity(_ line: String) {
        if let index = messages.lastIndex(where: { $0.role == .assistant }) {
            messages[index].activity.append(line)
        } else {
            messages.append(ChatMessage(role: .notice, text: line))
        }
    }

    private func fail(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        state = .failed(message)
        if let backendError = error as? BackendError, case .http(409, _, _) = backendError {
            // The server closed the conversation (e.g. it expired): start fresh next time.
            conversationID = nil
        }
        if let backendError = error as? BackendError, case .http(404, _, _) = backendError {
            conversationID = nil
        }
    }
}
