import Foundation

public enum FocusPhase: String, Codable, Sendable {
    case focus, shortBreak, longBreak

    public var isBreak: Bool { self != .focus }
}

public struct FocusConfiguration: Codable, Hashable, Sendable {
    public enum Mode: String, Codable, Sendable { case timer, pomodoro }

    public var mode: Mode
    public var focusMinutes: Int
    public var shortBreakMinutes: Int
    public var longBreakMinutes: Int
    /// Number of focus phases before a long break (pomodoro).
    public var cyclesBeforeLongBreak: Int
    /// Total focus phases in a pomodoro session.
    public var totalCycles: Int

    public init(mode: Mode = .timer, focusMinutes: Int = 25, shortBreakMinutes: Int = 5, longBreakMinutes: Int = 15,
                cyclesBeforeLongBreak: Int = 4, totalCycles: Int = 4) {
        self.mode = mode
        self.focusMinutes = max(1, focusMinutes)
        self.shortBreakMinutes = max(1, shortBreakMinutes)
        self.longBreakMinutes = max(1, longBreakMinutes)
        self.cyclesBeforeLongBreak = max(1, cyclesBeforeLongBreak)
        self.totalCycles = max(1, totalCycles)
    }

    public static let pomodoro = FocusConfiguration(mode: .pomodoro)

    public func duration(of phase: FocusPhase) -> TimeInterval {
        switch phase {
        case .focus: TimeInterval(focusMinutes * 60)
        case .shortBreak: TimeInterval(shortBreakMinutes * 60)
        case .longBreak: TimeInterval(longBreakMinutes * 60)
        }
    }
}

/// Deterministic focus/pomodoro state machine. All transitions take `now` explicitly so the
/// same state can be persisted (App Group), restored, and rendered by widgets and the
/// Live Activity without a running process.
public struct FocusTimerState: Codable, Hashable, Sendable {
    public enum Status: String, Codable, Sendable { case idle, running, paused, finished }

    public var configuration: FocusConfiguration
    public var status: Status
    public var phase: FocusPhase
    /// 1-based index of the current focus cycle.
    public var cycle: Int
    public var sessionStartedAt: Date?
    public var phaseEndsAt: Date?
    public var pausedRemaining: TimeInterval?
    /// Focus seconds completed in finished focus phases (breaks excluded).
    public var accumulatedFocusSeconds: TimeInterval
    /// When the current running stretch of the current phase started (for accounting).
    public var phaseResumedAt: Date?
    public var label: String?
    public var category: String?
    public var taskID: UUID?

    public init(configuration: FocusConfiguration = FocusConfiguration()) {
        self.configuration = configuration
        self.status = .idle
        self.phase = .focus
        self.cycle = 1
        self.accumulatedFocusSeconds = 0
    }

    public enum Event: Equatable, Sendable {
        case phaseCompleted(FocusPhase)
        case sessionFinished
    }

    // MARK: Transitions

    public mutating func start(now: Date, label: String? = nil, category: String? = nil, taskID: UUID? = nil) {
        let configuration = self.configuration
        self = FocusTimerState(configuration: configuration)
        self.label = label
        self.category = category
        self.taskID = taskID
        status = .running
        sessionStartedAt = now
        phaseResumedAt = now
        phaseEndsAt = now.addingTimeInterval(configuration.duration(of: .focus))
    }

    public mutating func pause(now: Date) {
        _ = tick(now: now)
        guard status == .running, let ends = phaseEndsAt else { return }
        accountFocus(until: now)
        pausedRemaining = max(0, ends.timeIntervalSince(now))
        phaseEndsAt = nil
        phaseResumedAt = nil
        status = .paused
    }

    public mutating func resume(now: Date) {
        guard status == .paused, let remaining = pausedRemaining else { return }
        phaseEndsAt = now.addingTimeInterval(remaining)
        phaseResumedAt = now
        pausedRemaining = nil
        status = .running
    }

    /// Stops the session early. Focus time already spent is kept.
    public mutating func stop(now: Date) {
        if status == .running {
            _ = tick(now: now)
        }
        if status == .running { accountFocus(until: now) }
        status = .finished
        phaseEndsAt = nil
        pausedRemaining = nil
        phaseResumedAt = nil
    }

    /// Skips the rest of the current phase.
    @discardableResult
    public mutating func skipPhase(now: Date) -> [Event] {
        guard status == .running || status == .paused else { return [] }
        if status == .running { accountFocus(until: now) }
        return advance(from: phase, at: now, countFullPhase: false)
    }

    /// Advances through every phase boundary passed since the last tick.
    @discardableResult
    public mutating func tick(now: Date) -> [Event] {
        var events: [Event] = []
        while status == .running, let ends = phaseEndsAt, ends <= now {
            events += advance(from: phase, at: ends, countFullPhase: true)
        }
        return events
    }

    // MARK: Queries

    public func remaining(now: Date) -> TimeInterval {
        switch status {
        case .running: return max(0, (phaseEndsAt ?? now).timeIntervalSince(now))
        case .paused: return pausedRemaining ?? 0
        case .idle: return configuration.duration(of: .focus)
        case .finished: return 0
        }
    }

    /// Progress of the current phase, 0…1.
    public func phaseProgress(now: Date) -> Double {
        let total = configuration.duration(of: phase)
        guard total > 0 else { return 0 }
        return min(1, max(0, 1 - remaining(now: now) / total))
    }

    /// Total focused seconds including the running portion of the current focus phase.
    public func focusedSeconds(now: Date) -> TimeInterval {
        var total = accumulatedFocusSeconds
        if status == .running, phase == .focus, let resumed = phaseResumedAt {
            total += max(0, min(now, phaseEndsAt ?? now).timeIntervalSince(resumed))
        }
        return total
    }

    // MARK: Private

    private mutating func accountFocus(until date: Date) {
        guard phase == .focus, let resumed = phaseResumedAt else { return }
        let end = min(date, phaseEndsAt ?? date)
        accumulatedFocusSeconds += max(0, end.timeIntervalSince(resumed))
        phaseResumedAt = date
    }

    private mutating func advance(from finished: FocusPhase, at date: Date, countFullPhase: Bool) -> [Event] {
        if countFullPhase && finished == .focus { accountFocus(until: date) }
        var events: [Event] = [.phaseCompleted(finished)]

        guard configuration.mode == .pomodoro else {
            status = .finished
            phaseEndsAt = nil
            pausedRemaining = nil
            phaseResumedAt = nil
            events.append(.sessionFinished)
            return events
        }

        let next: FocusPhase
        if finished == .focus {
            if cycle >= configuration.totalCycles {
                status = .finished
                phaseEndsAt = nil
                pausedRemaining = nil
                phaseResumedAt = nil
                events.append(.sessionFinished)
                return events
            }
            next = cycle % configuration.cyclesBeforeLongBreak == 0 ? .longBreak : .shortBreak
        } else {
            next = .focus
            cycle += 1
        }
        phase = next
        status = .running
        pausedRemaining = nil
        phaseResumedAt = date
        phaseEndsAt = date.addingTimeInterval(configuration.duration(of: next))
        return events
    }
}

/// A recorded focus session (value form of the SwiftData `FocusSession`).
public struct FocusSessionSnapshot: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var startedAt: Date
    public var endedAt: Date
    public var focusedSeconds: TimeInterval
    public var category: String?
    public var label: String?
    public var wasCompleted: Bool

    public init(id: UUID = UUID(), startedAt: Date, endedAt: Date, focusedSeconds: TimeInterval,
                category: String? = nil, label: String? = nil, wasCompleted: Bool = true) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.focusedSeconds = focusedSeconds
        self.category = category
        self.label = label
        self.wasCompleted = wasCompleted
    }
}
