import ActivityKit
import Foundation
import StandardCore

/// Live Activity for a running focus session (Lock Screen + Dynamic Island).
/// Shared by the app (starts/updates/ends it) and the widget extension (renders it).
public struct FocusActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var phase: FocusPhase
        /// When the current phase ends; nil while paused.
        public var phaseEndsAt: Date?
        public var pausedRemaining: TimeInterval?
        public var cycle: Int
        public var totalCycles: Int

        public init(phase: FocusPhase, phaseEndsAt: Date?, pausedRemaining: TimeInterval?, cycle: Int, totalCycles: Int) {
            self.phase = phase
            self.phaseEndsAt = phaseEndsAt
            self.pausedRemaining = pausedRemaining
            self.cycle = cycle
            self.totalCycles = totalCycles
        }

        public init(state: FocusTimerState) {
            self.init(phase: state.phase, phaseEndsAt: state.status == .running ? state.phaseEndsAt : nil,
                      pausedRemaining: state.status == .paused ? state.pausedRemaining : nil,
                      cycle: state.cycle, totalCycles: state.configuration.totalCycles)
        }

        public var isPaused: Bool { phaseEndsAt == nil }

        public var phaseTitle: String {
            switch phase {
            case .focus: "Focus"
            case .shortBreak: "Short break"
            case .longBreak: "Long break"
            }
        }
    }

    public var label: String
    public var category: String?

    public init(label: String, category: String?) {
        self.label = label
        self.category = category
    }
}
