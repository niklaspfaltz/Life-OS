import Foundation

public enum Mood: Int, Codable, CaseIterable, Sendable {
    case veryLow = 1, low, neutral, good, great

    public var label: String {
        switch self {
        case .veryLow: "Very low"
        case .low: "Low"
        case .neutral: "Okay"
        case .good: "Good"
        case .great: "Great"
        }
    }

    public var symbol: String {
        switch self {
        case .veryLow: "cloud.rain"
        case .low: "cloud"
        case .neutral: "cloud.sun"
        case .good: "sun.min"
        case .great: "sun.max"
        }
    }
}

public struct JournalEntrySnapshot: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var day: Date
    public var title: String
    public var body: String
    public var mood: Mood?
    public var gratitude: [String]
    public var tags: [String]
    public var createdAt: Date

    public init(id: UUID = UUID(), day: Date, title: String = "", body: String = "", mood: Mood? = nil,
                gratitude: [String] = [], tags: [String] = [], createdAt: Date = Date()) {
        self.id = id
        self.day = day
        self.title = title
        self.body = body
        self.mood = mood
        self.gratitude = gratitude
        self.tags = tags
        self.createdAt = createdAt
    }

    public var wordCount: Int {
        body.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }
}

public struct JournalSearch: Hashable, Sendable {
    public var text: String
    public var from: Date?
    public var to: Date?
    public var tag: String?
    public var mood: Mood?

    public init(text: String = "", from: Date? = nil, to: Date? = nil, tag: String? = nil, mood: Mood? = nil) {
        self.text = text
        self.from = from
        self.to = to
        self.tag = tag
        self.mood = mood
    }

    /// Matching entries, newest first. `to` is inclusive (whole day).
    public func apply(_ entries: [JournalEntrySnapshot], calendar: Calendar) -> [JournalEntrySnapshot] {
        entries.filter { entry in
            let day = calendar.startOfDay(for: entry.day)
            if let from, day < calendar.startOfDay(for: from) { return false }
            if let to, day > calendar.startOfDay(for: to) { return false }
            if let tag, !entry.tags.map(TextSearch.normalize).contains(TextSearch.normalize(tag)) { return false }
            if let mood, entry.mood != mood { return false }
            return TextSearch.matches(text, fields: [entry.title, entry.body] + entry.gratitude + entry.tags)
        }
        .sorted { $0.day != $1.day ? $0.day > $1.day : $0.createdAt > $1.createdAt }
    }
}

public enum JournalStatistics {
    /// Consecutive days with at least one entry, ending today (or yesterday if today is still empty).
    public static func writingStreak(entryDays: [Date], today: Date, calendar: Calendar) -> Int {
        let days = Set(entryDays.map { calendar.startOfDay(for: $0) })
        var cursor = calendar.startOfDay(for: today)
        if !days.contains(cursor) { cursor = DayMath.addDays(-1, to: cursor, calendar: calendar) }
        var streak = 0
        while days.contains(cursor) {
            streak += 1
            cursor = DayMath.addDays(-1, to: cursor, calendar: calendar)
        }
        return streak
    }

    public static func averageMood(_ entries: [JournalEntrySnapshot]) -> Double? {
        let moods = entries.compactMap { $0.mood?.rawValue }
        guard !moods.isEmpty else { return nil }
        return Double(moods.reduce(0, +)) / Double(moods.count)
    }
}

/// Reflection prompts for the journal and its widget. The prompt changes once per day and is
/// the same on every device for that day.
public enum JournalPrompts {
    public static let all: [String] = [
        "What mattered most today?",
        "What are you grateful for right now?",
        "What drained your energy, and what restored it?",
        "What did you learn today?",
        "What would make tomorrow a good day?",
        "Which moment would you like to remember?",
        "What did you avoid today, and why?",
        "Who made a difference to you today?",
        "What are you proud of this week?",
        "What is on your mind that you have not said out loud?",
        "What would you do differently if you had today again?",
        "Where did you spend your attention today?",
        "What small win can you celebrate?",
        "What do you need more of right now?",
        "What surprised you today?",
        "When did you feel most like yourself today?",
        "What did you say yes to that you would rather have declined?",
        "What was harder than it looked, and how did you get through it?",
        "What made you laugh today?",
        "Which conversation is still on your mind?",
        "What did your body tell you today?",
        "What did you notice today that you usually overlook?",
        "What are you looking forward to tomorrow?",
        "What did you do today that your future self will thank you for?",
        "What would you tell a friend who had your day?",
        "Where did time fly today, and where did it drag?",
        "What did you finish today, big or small?",
        "What do you want to remember about this week?",
        "What did you put off, and does it still matter?",
        "Which habit helped you today?",
        "What took courage today?",
        "What could you let go of before you sleep?",
        "What did someone do for you today?",
        "What did you do for someone else today?",
        "Which part of today felt calm?",
        "If today had a title, what would it be?",
        "What did you learn about yourself this week?",
        "Which question are you taking into tomorrow?",
        "What was the best thing you ate, saw or heard today?",
        "What are you curious about right now?",
    ]

    public static func prompt(for day: Date, calendar: Calendar) -> String {
        all[index(for: day, offset: 0, count: all.count, calendar: calendar)]
    }

    /// The day's place in a list of `count` prompts. Each day moves one on; `offset` ("Another
    /// question") jumps further, by a step that reaches every prompt before one comes back, so
    /// asking again does not just show tomorrow's.
    static func index(for day: Date, offset: Int, count: Int, calendar: Calendar) -> Int {
        guard count > 0 else { return 0 }
        let reference = calendar.date(from: DateComponents(year: 2024, month: 1, day: 1)) ?? Date(timeIntervalSince1970: 0)
        let ordinal = DayMath.daysBetween(reference, day, calendar: calendar)
        var step = max(2, count / 3)
        while gcd(step, count) != 1 { step += 1 }
        let raw = (ordinal % count) + (offset % count) * step % count
        return ((raw % count) + count) % count
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? abs(a) : gcd(b, a % b) }
}
