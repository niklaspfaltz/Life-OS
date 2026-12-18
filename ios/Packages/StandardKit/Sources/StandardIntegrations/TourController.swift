import Foundation
import Observation
import StandardCore

/// The hands-on tour on the real screens (`HandsOnTour`): which step shows now. It starts
/// after the first-run guide and from Settings → Help, and lives only while the app runs.
@MainActor
@Observable
public final class TourController {
    public private(set) var progress: TourProgress?

    public init() {}

    public var current: TourStep? { progress?.current }
    public var isActive: Bool { current != nil }
    /// "3 of 12".
    public var position: String { progress?.position ?? "" }
    public var isLast: Bool { progress?.isLast ?? false }

    /// Starts from the first step, for the user's tab bar.
    public func start(tabs: [AppModule]) {
        progress = TourProgress(steps: HandsOnTour.steps(tabs: tabs))
    }

    /// The user did something on a screen (touch and hold, pull to refresh …).
    public func record(_ event: TourEvent) {
        guard progress != nil else { return }
        progress?.record(event)
        endIfFinished()
    }

    /// A tab was opened.
    public func opened(_ screen: TourScreen) {
        guard progress != nil else { return }
        progress?.opened(screen)
        endIfFinished()
    }

    /// Next (or Done on the last step).
    public func next() {
        progress?.next()
        endIfFinished()
    }

    public func end() {
        progress = nil
    }

    private func endIfFinished() {
        if progress?.isFinished == true { progress = nil }
    }
}
