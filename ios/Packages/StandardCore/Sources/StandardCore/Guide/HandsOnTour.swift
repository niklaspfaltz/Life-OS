import Foundation

/// Where a tour step is shown: Home, a module in the tab bar, or More.
public enum TourScreen: Hashable, Sendable {
    case home
    case module(AppModule)
    case more
}

/// What moves the tour on: the user doing what the step asks, or Next.
public enum TourEvent: Hashable, Sendable {
    case next
    /// Touch and hold on Home: Home's edit mode began.
    case homeEditStarted
    /// Done in Home's edit mode.
    case homeEditEnded
    /// Pull to refresh on Home finished.
    case homeRefreshed
    /// A tab was opened.
    case opened(TourScreen)
}

/// The hands-on tour that follows the first-run guide (and Settings → Help): the user tries
/// each gesture on the real screens, and the step that follows shows what it did.
public struct TourStep: Identifiable, Hashable, Sendable {
    public enum Gesture: String, Hashable, Sendable {
        case tap, touchAndHold, pullDown, swipe, look

        /// SF Symbol for the gesture.
        public var symbol: String {
            switch self {
            case .tap: "hand.tap"
            case .touchAndHold: "hand.point.up.left"
            case .pullDown: "arrow.down"
            case .swipe: "hand.draw"
            case .look: "eye"
            }
        }
    }

    /// Where the card sits when the step has no anchor on screen.
    public enum Placement: String, Hashable, Sendable { case top, bottom }

    public let id: String
    public let screen: TourScreen
    /// A view on `screen` marked with this id is highlighted; nil when the step points elsewhere
    /// (the tab bar or the toolbar).
    public let anchor: String?
    public let placement: Placement
    public let gesture: Gesture
    public let title: String
    public let message: String
    /// What completes the step besides Next (which always works, so nobody gets stuck).
    public let until: TourEvent

    public init(id: String, screen: TourScreen, anchor: String? = nil, placement: Placement = .bottom, gesture: Gesture,
                title: String, message: String, until: TourEvent = .next) {
        self.id = id
        self.screen = screen
        self.anchor = anchor
        self.placement = placement
        self.gesture = gesture
        self.title = title
        self.message = message
        self.until = until
    }
}

public enum HandsOnTour {
    /// Anchor ids the screens mark.
    public static let firstCardAnchor = "home.firstCard"
    public static let dayIdeasAnchor = "home.dayIdeas"

    /// The steps for the user's tab bar: Home first, then each module next to it, then More.
    public static func steps(tabs: [AppModule]) -> [TourStep] {
        var steps: [TourStep] = [
            TourStep(id: "home.hold", screen: .home, anchor: firstCardAnchor, gesture: .touchAndHold,
                     title: "Touch and hold a card",
                     message: "Home is yours to arrange. Try it: touch and hold any card, then tap Edit Home. The same menu makes a card small or wide, or takes it off Home.",
                     until: .homeEditStarted),
            TourStep(id: "home.arrange", screen: .home, placement: .bottom, gesture: .look,
                     title: "Arrange Home",
                     message: "Drag a card to move it; − takes it off and the arrows make it small or wide. + (top left) adds widgets like the flip clock, screen time or focus. Tap Done (top right) when it looks right.",
                     until: .homeEditEnded),
            TourStep(id: "home.refresh", screen: .home, anchor: firstCardAnchor, gesture: .pullDown,
                     title: "Pull down to refresh",
                     message: "Pull Home down: your calendars, the weather and your mail update at once.",
                     until: .homeRefreshed),
            TourStep(id: "home.ideas", screen: .home, anchor: dayIdeasAnchor, placement: .top, gesture: .look,
                     title: "Ideas for your free time",
                     message: "Life OS finds the gaps in your day and suggests what fits your focus and the weather. Plan puts one in your day, Calendar adds it to your calendar, Not today hides it."),
        ]
        var previous = TourScreen.home
        for module in tabs where module != .home && module != .settings {
            steps.append(TourStep(id: "open.\(module.rawValue)", screen: previous, gesture: .tap,
                                  title: "Open \(module.title)",
                                  message: "Tap \(module.title) in the tab bar below.",
                                  until: .opened(.module(module))))
            steps.append(TourStep(id: "\(module.rawValue).about", screen: .module(module), gesture: .look,
                                  title: module.title, message: about(module)))
            previous = .module(module)
        }
        steps.append(TourStep(id: "open.more", screen: previous, gesture: .tap,
                              title: "Open More", message: "Tap More in the tab bar below.", until: .opened(.more)))
        steps.append(TourStep(id: "more.about", screen: .more, gesture: .look,
                              title: "Everything else",
                              message: "Habits, goals, focus, travel, screen time, free time and Settings are here. Change the tabs in Settings → Home & tab bar, and take this tour again in Settings → Help."))
        return steps
    }

    /// What to try on a module's screen.
    static func about(_ module: AppModule) -> String {
        switch module {
        case .planner:
            "Tap + for an event or a time block, the wand to plan your day around your appointments, and the sun for the day planner. Touch and hold an entry that doesn't concern you to leave it out."
        case .tasks:
            "Tap + to add a task. Swipe a task right to complete it, or left to move it to tomorrow or delete it. Tap it for dates, priority and repeats."
        case .journal:
            "Tap + to write. Every day brings a new question; the circling arrows show another, and Template starts you off with three good things or a brain dump."
        case .habits:
            "Tap a day to check a habit off; every day you keep it grows your streak."
        case .focus:
            "Start a focus session; the timer keeps running on the Lock Screen and in the Dynamic Island."
        case .goals:
            "Set a goal with milestones; tasks linked to it move it forward."
        case .health:
            "Sleep, steps and workouts from Apple Health next to your plans. Read only."
        case .collector:
            "Collect what you love, with photos, a wishlist and statistics."
        case .knowledge:
            "Notes, ideas and quotes; write by hand with Apple Pencil or your finger."
        case .freeTime:
            "Log what you did with your free time; each week shows how much of it was unproductive."
        case .insights:
            "Your week and month: tasks done, focus time, habits and sleep."
        case .modules:
            "Build your own trackers with the fields you need, and put them on Home."
        case .travel:
            "Maps, directions with the right bus or train, and saved trips with live delays."
        case .screenTime:
            "Log your screen time, set a goal and see the trend."
        case .home, .settings:
            ""
        }
    }
}

/// Where the user is in the tour. Pure, so the rules are tested without the app.
public struct TourProgress: Hashable, Sendable {
    public private(set) var steps: [TourStep]
    public private(set) var index: Int

    public init(steps: [TourStep]) {
        self.steps = steps
        index = 0
    }

    public var current: TourStep? { steps.indices.contains(index) ? steps[index] : nil }
    public var isFinished: Bool { current == nil }
    public var isLast: Bool { index == steps.count - 1 }
    /// "3 of 12".
    public var position: String { "\(min(index + 1, steps.count)) of \(steps.count)" }

    /// The user did something: the step moves on when it was what the step asked for.
    @discardableResult
    public mutating func record(_ event: TourEvent) -> Bool {
        guard let step = current, event != .next, step.until == event else { return false }
        index += 1
        return true
    }

    /// A tab was opened: the step that asked for it is done; any other tab skips ahead to its
    /// first step, so the card never waits on a screen the user left.
    public mutating func opened(_ screen: TourScreen) {
        if !record(.opened(screen)) { follow(to: screen) }
    }

    /// Next: always moves on.
    public mutating func next() {
        guard !isFinished else { return }
        index += 1
    }

    /// The tab bar moved on its own (the user opened a tab the tour has not asked for yet):
    /// the tour skips ahead to that tab's step, so the card never sits on a screen the user left.
    public mutating func follow(to screen: TourScreen) {
        guard let step = current, step.screen != screen else { return }
        if let target = steps[index...].firstIndex(where: { $0.screen == screen }) { index = target }
    }
}
