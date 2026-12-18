import Foundation

/// A part of the day the user writes in: a morning page looks ahead, the evening reflection
/// looks back.
public enum JournalMoment: String, Codable, CaseIterable, Sendable, Identifiable {
    case morning, evening

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .morning: "Morning page"
        case .evening: "Evening reflection"
        }
    }

    public var symbol: String {
        switch self {
        case .morning: "sunrise"
        case .evening: "moon.stars"
        }
    }

    /// Entries are not marked with their moment: one written before 15:00 counts as a
    /// morning page, a later one as an evening reflection.
    public static let splitMinutes = 15 * 60

    public static func of(_ date: Date, calendar: Calendar) -> JournalMoment {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0) < splitMinutes ? .morning : .evening
    }
}

/// When the user journals: not at all, in the morning, in the evening or both, at which
/// times, and whether STANDARD reminds them and opens the evening reflection by itself.
public struct JournalSchedule: Codable, Hashable, Sendable {
    public enum Moments: String, Codable, CaseIterable, Sendable, Identifiable {
        case off, morning, evening, both

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .off: "When I feel like it"
            case .morning: "Mornings"
            case .evening: "Evenings"
            case .both: "Mornings and evenings"
            }
        }

        public var moments: [JournalMoment] {
            switch self {
            case .off: []
            case .morning: [.morning]
            case .evening: [.evening]
            case .both: [.morning, .evening]
            }
        }
    }

    public var moments: Moments
    /// Minutes after midnight.
    public var morningMinutes: Int
    public var eveningMinutes: Int
    /// A notification at each chosen time.
    public var reminders: Bool
    /// The evening reflection opens the first time STANDARD is used after the evening time.
    public var opensEveningReflection: Bool

    public static let morningRange = (4 * 60)...(12 * 60)
    public static let eveningRange = (16 * 60)...(23 * 60 + 30)

    public init(moments: Moments = .evening, morningMinutes: Int = 7 * 60 + 30, eveningMinutes: Int = 21 * 60,
                reminders: Bool = false, opensEveningReflection: Bool = true) {
        self.moments = moments
        self.morningMinutes = min(max(morningMinutes, Self.morningRange.lowerBound), Self.morningRange.upperBound)
        self.eveningMinutes = min(max(eveningMinutes, Self.eveningRange.lowerBound), Self.eveningRange.upperBound)
        self.reminders = reminders
        self.opensEveningReflection = opensEveningReflection
    }

    public func includes(_ moment: JournalMoment) -> Bool { moments.moments.contains(moment) }

    public func minutes(for moment: JournalMoment) -> Int {
        moment == .morning ? morningMinutes : eveningMinutes
    }

    /// Times for reminders, in minutes after midnight.
    public var reminderTimes: [(moment: JournalMoment, minutes: Int)] {
        guard reminders else { return [] }
        return moments.moments.map { ($0, minutes(for: $0)) }
    }

    /// Whether the evening reflection should open by itself now: the user writes in the
    /// evening, it is past the evening time (until 03:00), it has not opened today and there
    /// is no evening entry yet.
    public func eveningReflectionIsDue(now: Date, shownDay: String?, entryTimesToday: [Date], calendar: Calendar) -> Bool {
        guard includes(.evening), opensEveningReflection else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        guard minutes >= eveningMinutes else { return false }
        guard shownDay != DayMath.dayKey(now, calendar: calendar) else { return false }
        return !entryTimesToday.contains { JournalMoment.of($0, calendar: calendar) == .evening }
    }

    /// Earlier builds had one optional evening reminder.
    public static func migrated(eveningReminderMinutes: Int?) -> JournalSchedule {
        guard let minutes = eveningReminderMinutes else { return JournalSchedule() }
        return JournalSchedule(moments: .evening, eveningMinutes: minutes, reminders: true)
    }

    // Tolerant decoding: unknown or missing values fall back to the defaults.
    private enum CodingKeys: String, CodingKey { case moments, morningMinutes, eveningMinutes, reminders, opensEveningReflection }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = JournalSchedule()
        self.init(moments: (try? c.decode(Moments.self, forKey: .moments)) ?? fallback.moments,
                  morningMinutes: (try? c.decode(Int.self, forKey: .morningMinutes)) ?? fallback.morningMinutes,
                  eveningMinutes: (try? c.decode(Int.self, forKey: .eveningMinutes)) ?? fallback.eveningMinutes,
                  reminders: (try? c.decode(Bool.self, forKey: .reminders)) ?? fallback.reminders,
                  opensEveningReflection: (try? c.decode(Bool.self, forKey: .opensEveningReflection)) ?? fallback.opensEveningReflection)
    }
}

extension JournalPrompts {
    /// Prompts for a morning page: intentions rather than looking back.
    public static let morning: [String] = [
        "What matters most today?",
        "How do you feel as the day starts?",
        "What would make today a good day?",
        "What are you looking forward to?",
        "What could get in the way today, and how will you handle it?",
        "Who would you like to be today?",
        "What is one thing you will do just for yourself today?",
        "What can you let go of today?",
        "Which task, done first, would make the rest easier?",
        "What are you grateful for this morning?",
        "What is the one thing that would make today a win?",
        "How did you sleep, and what does your body need today?",
        "Which conversation would you like to have today?",
        "What would you do today if you were not afraid?",
        "Which small step moves your biggest goal forward?",
        "Where will you find a quiet moment today?",
        "What could make someone else's day better?",
        "What did yesterday teach you for today?",
        "Which habit will you keep today?",
        "What can wait until tomorrow?",
        "What would you like to learn today?",
        "How do you want to feel tonight?",
        "What is already good about today?",
        "What deserves your full attention today?",
    ]

    /// Prompts for the evening reflection.
    public static let evening: [String] = all

    /// The day's prompt for `moment`; `offset` > 0 for another one ("Another question").
    public static func prompt(for day: Date, moment: JournalMoment, offset: Int = 0, calendar: Calendar) -> String {
        let list = moment == .morning ? morning : evening
        return list[index(for: day, offset: offset, count: list.count, calendar: calendar)]
    }
}
