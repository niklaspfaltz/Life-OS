import Foundation
import Testing
@testable import StandardCore

@Suite struct HandsOnTourTests {
    let steps = HandsOnTour.steps(tabs: TabConfiguration.default.primary)

    @Test func theTourStartsOnHomeWithTouchAndHold() throws {
        let first = try #require(steps.first)
        #expect(first.screen == .home && first.gesture == .touchAndHold && first.until == .homeEditStarted)
        #expect(first.anchor == HandsOnTour.firstCardAnchor)
        #expect(steps.map(\.id).prefix(4) == ["home.hold", "home.arrange", "home.refresh", "home.ideas"])
        #expect(steps.first { $0.until == .homeRefreshed }?.gesture == .pullDown)
    }

    @Test func itVisitsEveryTabAndEndsUnderMore() throws {
        // Planner, Tasks, Journal by default: each is opened from the screen before it, then explained.
        let opens = steps.compactMap { step -> TourScreen? in
            if case .opened(let screen) = step.until { return screen }
            return nil
        }
        #expect(opens == [.module(.planner), .module(.tasks), .module(.journal), .more])
        for (index, step) in steps.enumerated() {
            guard case .opened(let screen) = step.until else { continue }
            let following = try #require(steps.indices.contains(index + 1) ? steps[index + 1] : nil)
            #expect(following.screen == screen, "\(step.id) should be followed by a step on the tab it opens")
            #expect(step.gesture == .tap && step.message.contains("tab bar"))
        }
        let last = try #require(steps.last)
        #expect(last.screen == .more && last.until == .next && last.message.contains("Settings → Help"))
        // Another tab bar gives another tour.
        let custom = HandsOnTour.steps(tabs: [.habits, .focus, .goals])
        #expect(custom.contains { $0.id == "habits.about" } && !custom.contains { $0.id == "planner.about" })
    }

    @Test func everyStepSaysSomethingAndIdsAreUnique() {
        #expect(Set(steps.map(\.id)).count == steps.count)
        for module in AppModule.allCases where module != .home && module != .settings {
            #expect(!HandsOnTour.about(module).isEmpty, "\(module) has nothing to try")
        }
        for step in steps {
            #expect(!step.title.isEmpty && step.message.count > 20, "\(step.id)")
        }
    }

    @Test func doingWhatTheStepAsksMovesOnAndNextAlwaysWorks() {
        var tour = TourProgress(steps: steps)
        #expect(tour.position == "1 of \(steps.count)")
        // Something else does not count.
        #expect(!tour.record(.homeRefreshed) && tour.current?.id == "home.hold")
        #expect(tour.record(.homeEditStarted) && tour.current?.id == "home.arrange")
        #expect(tour.record(.homeEditEnded) && tour.current?.id == "home.refresh")
        // Next works on a step that waits for a gesture, so nobody gets stuck.
        tour.next()
        #expect(tour.current?.id == "home.ideas" && !tour.record(.next))
        tour.next()
        #expect(tour.current?.id == "open.planner")
        tour.opened(.module(.planner))
        #expect(tour.current?.id == "planner.about")
        while !tour.isLast { tour.next() }
        #expect(tour.current?.id == "more.about")
        tour.next()
        #expect(tour.isFinished && tour.current == nil)
        tour.next()
        #expect(tour.isFinished)
    }

    @Test func openingAnotherTabSkipsAheadButNeverBack() {
        var tour = TourProgress(steps: steps)
        // From the first step straight to Journal: the tour continues there.
        tour.opened(.module(.journal))
        #expect(tour.current?.id == "journal.about")
        // Back on Home there is nothing left to show: the step stays and waits for Journal.
        tour.opened(.home)
        #expect(tour.current?.id == "journal.about")
        tour.next()
        #expect(tour.current?.id == "open.more")
        tour.opened(.more)
        #expect(tour.current?.id == "more.about")
    }
}
