import Foundation
import Observation
import StandardCore
import StandardData

/// Keeps the backend mirror current and applies commands from external Claude clients
/// (docs/BRIDGE.md). Runs only on the device the user chose to handle Claude's requests.
@MainActor
@Observable
public final class BridgeSyncService {
    public private(set) var isSyncing = false
    public private(set) var lastSync: Date?
    public private(set) var lastError: String?
    /// External commands waiting for the user's approval (daily plans, Apple Calendar, …).
    public private(set) var awaiting: [ProposedChange] = []
    public private(set) var status: BridgeStatus?

    @ObservationIgnored private let backend: BackendClient
    @ObservationIgnored private let runner: ClaudeToolRunner
    @ObservationIgnored private let store: DataStore
    @ObservationIgnored private let preferences: PreferencesStore
    @ObservationIgnored private let external: ExternalDataLoader
    @ObservationIgnored private let reminders: ReminderScheduling
    @ObservationIgnored private let stateURL: URL
    @ObservationIgnored private var state: MirrorState
    @ObservationIgnored private var debounce: Task<Void, Never>?
    /// Asks the system for an APNs token (the app target calls registerForRemoteNotifications).
    @ObservationIgnored public var requestDeviceToken: (() -> Void)?
    @ObservationIgnored private var deviceToken: (token: String, environment: String)?

    /// Records per mirror request (the server accepts 5000).
    static let batchSize = 2000

    struct MirrorState: Codable {
        /// "kind:id" → hash of the last uploaded payload.
        var hashes: [String: String] = [:]
        var lastFullSync: Date?
        var pushedPermissions: ClaudePermissions?
        /// APNs token the server has for this device (nil: none registered).
        var registeredPushToken: String?
    }

    public init(backend: BackendClient, runner: ClaudeToolRunner, store: DataStore, preferences: PreferencesStore,
                external: ExternalDataLoader, reminders: ReminderScheduling, stateDirectory: URL) {
        self.backend = backend
        self.runner = runner
        self.store = store
        self.preferences = preferences
        self.external = external
        self.reminders = reminders
        self.stateURL = stateDirectory.appendingPathComponent("bridge-mirror-state.json")
        if let data = try? Data(contentsOf: stateURL), let saved = try? BridgeJSON.decoder().decode(MirrorState.self, from: data) {
            state = saved
        } else {
            state = MirrorState()
        }
    }

    /// Signed in, external access on, and this device handles Claude's requests.
    public var isActive: Bool {
        backend.isConfigured && backend.currentSession != nil && preferences.claudePermissions.externalAccessEnabled
            && preferences.handlesClaudeRequests
    }

    // MARK: Triggers

    /// Local data changed: sync a few seconds later (changes are batched).
    public func markDirty() {
        guard isActive else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    /// Pushes permissions, applies open commands, then uploads the mirror.
    /// A full sync replaces every allowed module on the server (launch, or after permission changes).
    public func sync(full: Bool = false) async {
        guard !isSyncing else { return }
        guard isActive else {
            await updatePushRegistration()
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let permissionsChanged = try await pushPermissionsIfNeeded()
            try await processCommands()
            let needsFull = full || permissionsChanged || state.lastFullSync == nil
                || Date().timeIntervalSince(state.lastFullSync ?? .distantPast) > 24 * 3600
            try await uploadMirror(full: needsFull)
            lastSync = Date()
            lastError = nil
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        await updatePushRegistration()
    }

    /// A push said commands are waiting: sync once any sync already running has finished
    /// (the system gives a background launch about 30 seconds).
    public func syncAfterPush() async {
        let deadline = Date().addingTimeInterval(20)
        while isSyncing, Date() < deadline {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        await sync()
    }

    // MARK: Push

    /// The system delivered the APNs token. `environment` is "development" for builds run
    /// from Xcode and "production" otherwise.
    public func didReceiveDeviceToken(_ token: Data, environment: String) async {
        deviceToken = (token.map { String(format: "%02x", $0) }.joined(), environment)
        await updatePushRegistration()
    }

    /// Only the device that answers Claude has its token on the server; any other state removes it.
    private func updatePushRegistration() async {
        guard backend.isConfigured, backend.currentSession != nil else { return }
        if isActive {
            guard let deviceToken else {
                requestDeviceToken?()
                return
            }
            guard state.registeredPushToken != deviceToken.token else { return }
            do {
                try await backend.registerPushToken(deviceToken.token, environment: deviceToken.environment)
                state.registeredPushToken = deviceToken.token
                save()
            } catch {
                // Not fatal: commands still arrive when the app opens. Retried at the next sync.
            }
        } else if state.registeredPushToken != nil {
            do {
                try await backend.removePushToken()
                state.registeredPushToken = nil
                save()
            } catch {
                // Retried at the next sync.
            }
        }
    }

    /// Sends the current permissions to the server (also used by Settings when access shrinks:
    /// the server then purges mirrored data and rejects queued writes immediately).
    public func pushPermissions() async throws {
        _ = try await backend.updatePermissions(preferences.claudePermissions)
        state.pushedPermissions = preferences.claudePermissions
        save()
    }

    public func refreshStatus() async {
        guard backend.isConfigured, backend.currentSession != nil else { status = nil; return }
        status = try? await backend.bridgeStatus()
    }

    /// Turns external access on and makes this device the one that handles requests.
    public func enableExternalAccess() async {
        preferences.claudePermissions.externalAccessEnabled = true
        preferences.handlesClaudeRequests = true
        await sync(full: true)
    }

    /// Signed in to another account or server: forgets what was uploaded, so the next sync
    /// sends everything Claude may see.
    public func resetForNewAccount() {
        debounce?.cancel()
        state = MirrorState()
        awaiting = []
        status = nil
        lastSync = nil
        lastError = nil
        save()
    }

    /// "Disconnect Claude": the server revokes every client, purges the mirror and rejects queued writes.
    public func disconnectAll() async throws {
        try await backend.disconnectExternalClients()
        preferences.claudePermissions.externalAccessEnabled = false
        state = MirrorState(pushedPermissions: preferences.claudePermissions, registeredPushToken: state.registeredPushToken)
        awaiting = []
        save()
        await updatePushRegistration()
        await refreshStatus()
    }

    // MARK: Decisions

    public func decide(_ commandID: String, approve: Bool) async {
        guard let change = awaiting.first(where: { $0.id == commandID }) else { return }
        awaiting.removeAll { $0.id == commandID }
        let ack: BridgeCommandAck
        if approve {
            let (value, isError) = runner.applyApproved(change)
            ack = isError ? BridgeCommandAck(commandID: commandID, status: .rejected, message: value["error"]?.stringValue)
                          : BridgeCommandAck(commandID: commandID, status: .applied)
        } else {
            _ = runner.reject(change)
            ack = BridgeCommandAck(commandID: commandID, status: .rejected, message: "The user declined this change.")
        }
        do {
            try await backend.acknowledge([ack])
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        markDirty()
    }

    /// Approves or rejects a deletion request; external requests are acknowledged to the server.
    public func resolveDeletion(_ pending: PendingDeletion, approve: Bool) async throws {
        let commandID = pending.remoteCommandID
        if approve { try store.claude.approve(pending) } else { try store.claude.reject(pending) }
        if let commandID, backend.currentSession != nil {
            let ack = BridgeCommandAck(commandID: commandID, status: approve ? .applied : .rejected,
                                       message: approve ? nil : "The user kept this item.")
            try? await backend.acknowledge([ack])
        }
        markDirty()
    }

    // MARK: Steps

    private func pushPermissionsIfNeeded() async throws -> Bool {
        guard state.pushedPermissions != preferences.claudePermissions else { return false }
        try await pushPermissions()
        return true
    }

    private func processCommands() async throws {
        let commands = try await backend.openCommands()
        let openIDs = Set(commands.map(\.id))
        awaiting.removeAll { !openIDs.contains($0.id) }
        let knownDeletionCommands = Set(store.claude.pendingDeletions().compactMap(\.remoteCommandID))
        var acks: [BridgeCommandAck] = []
        var newRequests = 0

        for command in commands {
            if awaiting.contains(where: { $0.id == command.id }) || knownDeletionCommands.contains(command.id) { continue }
            let resolution = await runner.handle(toolUseID: command.id, toolName: command.toolName, arguments: command.arguments,
                                                 clientName: command.clientName,
                                                 assignedID: command.assignedEntityID, remoteCommandID: command.id,
                                                 forceConfirmation: command.status == .awaitingUser) { [weak self] in
                await self?.records(for: [command.module]) ?? []
            }
            switch resolution {
            case .result(let value, let isError):
                if isError {
                    acks.append(BridgeCommandAck(commandID: command.id, status: .rejected, message: value["error"]?.stringValue))
                } else if value["status"]?.stringValue == "pending_user_approval" {
                    newRequests += 1 // acknowledged when the user decides (resolveDeletion)
                } else {
                    acks.append(BridgeCommandAck(commandID: command.id, status: .applied))
                }
            case .needsApproval(var change):
                change.id = command.id
                awaiting.append(change)
                newRequests += 1
            }
        }
        try await backend.acknowledge(acks)
        if newRequests > 0 {
            reminders.notifyClaudeRequest(title: "Claude is waiting for you",
                                          body: newRequests == 1 ? "One change needs your approval." : "\(newRequests) changes need your approval.")
        }
    }

    private func mirroredModules() -> (Set<AIModule>, includeHealth: Bool) {
        let permissions = preferences.claudePermissions
        let modules = Set(permissions.enabledModules)
        return (modules, permissions.healthDataAuthorized && modules.contains(.health))
    }

    private func records(for modules: Set<AIModule>) async -> [BridgeRecord] {
        let (allowed, includeHealth) = mirroredModules()
        let wanted = modules.intersection(allowed)
        // The day planner needs Apple Calendar events of the next two weeks even without calendar
        // access: it shares free and busy times, and entry titles only with calendar access.
        let now = Date()
        var eventWindow: DateInterval? = if wanted.contains(.calendar) {
            store.exporter.eventWindow(now: now)
        } else if wanted.contains(.planner) {
            store.exporter.plannerWindow(now: now)
        } else {
            nil
        }
        // Free time shares how the last week's days split: their calendar minutes, never titles.
        if wanted.contains(.freeTime) {
            let recent = store.exporter.freeTimeWindow(now: now)
            eventWindow = eventWindow.map { DateInterval(start: min($0.start, recent.start), end: max($0.end, recent.end)) } ?? recent
        }
        let data = await external.load(eventWindow: eventWindow, includeHealth: includeHealth && wanted.contains(.health))
        return store.exporter.records(for: wanted, external: data, includeHealth: includeHealth)
    }

    private func uploadMirror(full: Bool) async throws {
        let (modules, _) = mirroredModules()
        let records = await records(for: modules)
        var hashes: [String: String] = [:]
        var changed: [BridgeRecord] = []
        for record in records {
            let key = "\(record.kind.rawValue):\(record.id)"
            let hash = Self.hash(record)
            hashes[key] = hash
            if full || state.hashes[key] != hash { changed.append(record) }
        }
        let deletions = full ? [] : state.hashes.keys.filter { hashes[$0] == nil }.compactMap(Self.key(from:))
        guard full || !changed.isEmpty || !deletions.isEmpty else { return }

        let timeZone = store.planner.calendar.timeZone.identifier
        var batches = stride(from: 0, to: max(changed.count, 1), by: Self.batchSize).map {
            Array(changed[$0..<min($0 + Self.batchSize, changed.count)])
        }
        if batches.isEmpty { batches = [[]] }
        for (index, batch) in batches.enumerated() {
            let upload = BridgeUpload(replaceModules: full && index == 0 ? modules.sorted { $0.rawValue < $1.rawValue } : [],
                                      upserts: batch, deletions: index == 0 ? deletions : [], timeZoneIdentifier: timeZone)
            _ = try await backend.uploadMirror(upload)
        }
        state.hashes = hashes
        if full { state.lastFullSync = Date() }
        save()
    }

    private static func key(from string: String) -> BridgeRecordKey? {
        guard let separator = string.firstIndex(of: ":"), let kind = EntityKind(rawValue: String(string[..<separator])) else { return nil }
        return BridgeRecordKey(kind: kind, id: String(string[string.index(after: separator)...]))
    }

    static func hash(_ record: BridgeRecord) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload = (try? encoder.encode(record.payload)) ?? Data()
        return SHA256Digest.hex(record.module.rawValue + "|" + (String(data: payload, encoding: .utf8) ?? ""))
    }

    private func save() {
        guard let data = try? BridgeJSON.encoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: stateURL, options: .atomic)
    }
}
