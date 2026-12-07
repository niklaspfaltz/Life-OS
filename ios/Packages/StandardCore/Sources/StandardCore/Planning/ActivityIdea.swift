import Foundation

/// Something worth doing with free time: a run, calling a friend, planning the week.
public struct ActivityIdea: Codable, Hashable, Sendable, Identifiable {
    public enum Category: String, Codable, CaseIterable, Sendable, Identifiable {
        case movement, outdoors, mind, rest, learning, creative, social, home, planning

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .movement: "Movement"
            case .outdoors: "Outdoors"
            case .mind: "Mind"
            case .rest: "Rest"
            case .learning: "Learning"
            case .creative: "Creative"
            case .social: "Friends and family"
            case .home: "Home"
            case .planning: "Planning"
            }
        }

        /// Symbol for ideas the user or Claude added.
        public var symbol: String {
            switch self {
            case .movement: "figure.walk"
            case .outdoors: "tree"
            case .mind: "brain.head.profile"
            case .rest: "cup.and.saucer"
            case .learning: "graduationcap"
            case .creative: "paintpalette"
            case .social: "person.2"
            case .home: "house"
            case .planning: "checklist"
            }
        }
    }

    public enum TimeOfDay: String, Codable, CaseIterable, Sendable, Identifiable {
        case morning, midday, afternoon, evening

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .morning: "Morning"
            case .midday: "Midday"
            case .afternoon: "Afternoon"
            case .evening: "Evening"
            }
        }

        /// Minutes since midnight.
        public var range: Range<Int> {
            switch self {
            case .morning: 5 * 60..<11 * 60
            case .midday: 11 * 60..<14 * 60
            case .afternoon: 14 * 60..<18 * 60
            case .evening: 18 * 60..<23 * 60
            }
        }
    }

    public enum Origin: String, Codable, Sendable { case builtIn, user, claude }

    public var id: String
    public var title: String
    public var symbol: String
    public var minutes: Int
    public var category: Category
    /// Empty: any time of day.
    public var times: [TimeOfDay]
    /// Only on weekends, public holidays and days off (a day trip, a museum).
    public var freeDaysOnly: Bool
    /// 1 = Sunday … 7 = Saturday; nil: any day.
    public var weekdays: [Int]?
    public var origin: Origin

    public init(id: String, title: String, symbol: String, minutes: Int, category: Category, times: [TimeOfDay] = [],
                freeDaysOnly: Bool = false, weekdays: [Int]? = nil, origin: Origin = .builtIn) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.minutes = minutes
        self.category = category
        self.times = times
        self.freeDaysOnly = freeDaysOnly
        self.weekdays = weekdays
        self.origin = origin
    }

    public static let titleLimit = 60
    public static let minutesRange = 5...480
    public static let customLimit = 60

    public var detail: String {
        var parts = [Self.duration(minutes)]
        if !times.isEmpty { parts.append(times.map(\.title).joined(separator: ", ")) }
        if freeDaysOnly { parts.append("Free days") }
        return parts.joined(separator: " · ")
    }

    public static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// Ideas the app starts with. The ids are stable: "not interested" and liked ideas refer to them.
    public static let builtIn: [ActivityIdea] = [
        ActivityIdea(id: "run", title: "Go for a run", symbol: "figure.run", minutes: 30, category: .movement, times: [.morning, .evening]),
        ActivityIdea(id: "walk", title: "Take a walk", symbol: "figure.walk", minutes: 30, category: .movement),
        ActivityIdea(id: "strength", title: "Strength workout", symbol: "dumbbell", minutes: 40, category: .movement,
                     times: [.morning, .afternoon, .evening]),
        ActivityIdea(id: "yoga", title: "Yoga", symbol: "figure.yoga", minutes: 20, category: .movement, times: [.morning, .evening]),
        ActivityIdea(id: "stretch", title: "Stretch for a few minutes", symbol: "figure.flexibility", minutes: 15, category: .movement),
        ActivityIdea(id: "bike", title: "Ride your bike", symbol: "bicycle", minutes: 60, category: .movement,
                     times: [.morning, .afternoon]),
        ActivityIdea(id: "swim", title: "Go swimming", symbol: "figure.pool.swim", minutes: 60, category: .movement,
                     times: [.morning, .afternoon, .evening]),
        ActivityIdea(id: "dance", title: "Dance to a few songs", symbol: "figure.dance", minutes: 20, category: .movement,
                     times: [.afternoon, .evening]),
        ActivityIdea(id: "hike", title: "Go on a hike", symbol: "figure.hiking", minutes: 180, category: .outdoors,
                     times: [.morning, .midday], freeDaysOnly: true),
        ActivityIdea(id: "podcast-walk", title: "Walk with a podcast", symbol: "headphones", minutes: 40, category: .outdoors),
        ActivityIdea(id: "photo-walk", title: "Photo walk", symbol: "camera", minutes: 60, category: .outdoors,
                     times: [.afternoon, .evening]),
        ActivityIdea(id: "picnic", title: "Have a picnic", symbol: "basket", minutes: 120, category: .outdoors,
                     times: [.midday, .afternoon], freeDaysOnly: true),
        ActivityIdea(id: "day-trip", title: "Day trip somewhere new", symbol: "car", minutes: 300, category: .outdoors,
                     times: [.morning], freeDaysOnly: true),
        ActivityIdea(id: "meditate", title: "Meditate", symbol: "figure.mind.and.body", minutes: 10, category: .mind,
                     times: [.morning, .evening]),
        ActivityIdea(id: "read", title: "Read a book", symbol: "book", minutes: 30, category: .mind, times: [.afternoon, .evening]),
        ActivityIdea(id: "journal", title: "Write in your journal", symbol: "square.and.pencil", minutes: 10, category: .mind,
                     times: [.evening]),
        ActivityIdea(id: "breathe", title: "Breathing break", symbol: "wind", minutes: 5, category: .rest),
        ActivityIdea(id: "nap", title: "Power nap", symbol: "zzz", minutes: 20, category: .rest, times: [.midday, .afternoon]),
        ActivityIdea(id: "phone-free", title: "Phone-free hour", symbol: "iphone.slash", minutes: 60, category: .rest,
                     times: [.evening]),
        ActivityIdea(id: "language", title: "Practise a language", symbol: "character.bubble", minutes: 20, category: .learning),
        ActivityIdea(id: "learn", title: "Learn something new", symbol: "graduationcap", minutes: 45, category: .learning,
                     times: [.afternoon, .evening]),
        ActivityIdea(id: "museum", title: "Visit a museum", symbol: "building.columns", minutes: 120, category: .learning,
                     times: [.midday, .afternoon], freeDaysOnly: true),
        ActivityIdea(id: "instrument", title: "Play an instrument", symbol: "music.note", minutes: 30, category: .creative,
                     times: [.afternoon, .evening]),
        ActivityIdea(id: "draw", title: "Draw or sketch", symbol: "paintbrush.pointed", minutes: 30, category: .creative),
        ActivityIdea(id: "write", title: "Write something", symbol: "pencil", minutes: 30, category: .creative),
        ActivityIdea(id: "call", title: "Call someone you miss", symbol: "phone", minutes: 20, category: .social,
                     times: [.afternoon, .evening]),
        ActivityIdea(id: "meet-friend", title: "Meet a friend", symbol: "person.2", minutes: 90, category: .social,
                     times: [.afternoon, .evening]),
        ActivityIdea(id: "kind-message", title: "Send someone a kind message", symbol: "envelope", minutes: 5, category: .social),
        ActivityIdea(id: "cafe", title: "Try a new café", symbol: "cup.and.saucer", minutes: 60, category: .social,
                     times: [.midday, .afternoon], freeDaysOnly: true),
        ActivityIdea(id: "tidy", title: "Tidy up for 20 minutes", symbol: "sparkles", minutes: 20, category: .home),
        ActivityIdea(id: "declutter", title: "Declutter a drawer or shelf", symbol: "shippingbox", minutes: 45, category: .home,
                     times: [.afternoon]),
        ActivityIdea(id: "cook", title: "Cook something new", symbol: "frying.pan", minutes: 60, category: .home, times: [.evening]),
        ActivityIdea(id: "meal-prep", title: "Prepare meals for the week", symbol: "takeoutbag.and.cup.and.straw", minutes: 90,
                     category: .home, times: [.afternoon], freeDaysOnly: true),
        ActivityIdea(id: "plants", title: "Look after your plants", symbol: "leaf", minutes: 10, category: .home),
        ActivityIdea(id: "plan-week", title: "Plan the coming week", symbol: "calendar.badge.clock", minutes: 20, category: .planning,
                     times: [.afternoon, .evening], weekdays: [1]),
        ActivityIdea(id: "budget", title: "Check your budget", symbol: "creditcard", minutes: 20, category: .planning,
                     weekdays: [1, 7]),
        ActivityIdea(id: "review-goals", title: "Review your goals", symbol: "target", minutes: 15, category: .planning,
                     weekdays: [1, 4]),
    ]
}
