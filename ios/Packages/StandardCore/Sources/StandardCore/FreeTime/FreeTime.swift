import Foundation

/// How an activity done in free time counts. The user's own Claude decides through
/// `rate_free_time`; the user can overrule it in the app, and Claude cannot change that.
public enum FreeTimeRating: String, Codable, CaseIterable, Hashable, Sendable {
    case productive, neutral, unproductive

    public var title: String {
        switch self {
        case .productive: "Productive"
        case .neutral: "Neutral"
        case .unproductive: "Unproductive"
        }
    }
}

public struct FreeTimeError: Error, Equatable, Sendable, LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// One thing the user did in their free time on one day, and for how long.
public struct FreeTimeEntrySnapshot: Identifiable, Hashable, Sendable {
    public var id: UUID
    /// Start of the day.
    public var day: Date
    public var activity: String
    public var minutes: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), day: Date, activity: String, minutes: Int, createdAt: Date, updatedAt: Date? = nil) {
        self.id = id
        self.day = day
        self.activity = activity
        self.minutes = minutes
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }
}

/// Rules shared by the Free time screen, the evening reflection and Claude's tools.
public enum FreeTimeLog {
    public static let activityLimit = 60
    public static let minutesRange = 1...(24 * 60)
    /// Everything logged for one day together.
    public static let dayLimit = 24 * 60
    /// Days of entries Claude can read: twelve weeks.
    public static let sharedDays = 84

    /// The key two spellings of one activity share ("Gaming", " gaming", "Gámíng").
    public static func key(_ activity: String) -> String { EventClassifier.fold(collapsed(activity)) }

    /// The activity as it is stored: trimmed, with single spaces.
    public static func validatedActivity(_ text: String) throws -> String {
        let activity = collapsed(text)
        guard !activity.isEmpty else { throw FreeTimeError("Name what you did.") }
        guard activity.count <= activityLimit else {
            throw FreeTimeError("An activity may be at most \(activityLimit) characters.")
        }
        return activity
    }

    public static func validate(minutes: Int) throws {
        guard minutesRange.contains(minutes) else {
            throw FreeTimeError("The time must be between 1 minute and 24 hours.")
        }
    }

    /// Checks a day after a change: at most 24 hours logged in all.
    public static func checkDay(totalMinutes: Int) throws {
        guard totalMinutes <= dayLimit else {
            throw FreeTimeError("A day has 24 hours. Together the entries of this day would be \(duration(totalMinutes)).")
        }
    }

    /// "45 min", "2 h", "1 h 30 min".
    public static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    /// Activities to offer when logging: those done on the most days first, then the most
    /// time, each as the user wrote it last.
    public static func recentActivities(_ entries: [FreeTimeEntrySnapshot], limit: Int = 8) -> [String] {
        struct Tally { var title = ""; var days = Set<Date>(); var minutes = 0 }
        var tallies: [String: Tally] = [:]
        for entry in byCreation(entries) {
            let key = key(entry.activity)
            guard !key.isEmpty else { continue }
            tallies[key, default: Tally()].title = collapsed(entry.activity)
            tallies[key]?.days.insert(entry.day)
            tallies[key]?.minutes += entry.minutes
        }
        return tallies.sorted { a, b in
            if a.value.days.count != b.value.days.count { return a.value.days.count > b.value.days.count }
            if a.value.minutes != b.value.minutes { return a.value.minutes > b.value.minutes }
            return a.key < b.key
        }
        .prefix(max(limit, 0)).map(\.value.title)
    }

    /// The time a − or + gives: quarter hours, and five minutes below a quarter hour.
    public static func step(_ minutes: Int, up: Bool) -> Int {
        let m = min(max(minutes, minutesRange.lowerBound), minutesRange.upperBound)
        if up {
            let next = m < 15 ? (m / 5 + 1) * 5 : (m / 15 + 1) * 15
            return min(next, minutesRange.upperBound)
        }
        if m <= 15 {
            let lower = m % 5 == 0 ? m - 5 : m - m % 5
            return max(lower, min(m, 5))
        }
        return m % 15 == 0 ? m - 15 : m - m % 15
    }

    static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Oldest first: by when they were made, then by id.
    public static func byCreation(_ entries: [FreeTimeEntrySnapshot]) -> [FreeTimeEntrySnapshot] {
        entries.sorted { $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.id.uuidString < $1.id.uuidString }
    }

    /// Adds time to a day (`logged` are its entries): to the activity's entry if the day has
    /// one, else as a new entry.
    public static func add(_ activity: String, minutes: Int, to logged: [FreeTimeEntrySnapshot]) throws -> FreeTimeChanges {
        let activity = try validatedActivity(activity)
        try validate(minutes: minutes)
        var changes = FreeTimeChanges()
        let wanted = Self.key(activity)
        if let existing = byCreation(logged).first(where: { Self.key($0.activity) == wanted }) {
            changes.updates.append(.init(id: existing.id, activity: existing.activity, minutes: min(existing.minutes + minutes, minutesRange.upperBound)))
        } else {
            changes.inserts.append(.init(activity: activity, minutes: minutes))
        }
        try checkDay(totalMinutes: changes.dayTotal(logged: logged))
        return changes
    }

    /// Changes one entry of a day. Renamed to another activity of the same day, the two
    /// become one entry with their time added up.
    public static func edit(_ id: UUID, activity: String, minutes: Int, in logged: [FreeTimeEntrySnapshot]) throws -> FreeTimeChanges {
        let activity = try validatedActivity(activity)
        try validate(minutes: minutes)
        guard logged.contains(where: { $0.id == id }) else { throw FreeTimeError("This entry no longer exists.") }
        var changes = FreeTimeChanges()
        let wanted = Self.key(activity)
        if let other = byCreation(logged).first(where: { $0.id != id && Self.key($0.activity) == wanted }) {
            changes.updates.append(.init(id: other.id, activity: other.activity, minutes: min(other.minutes + minutes, minutesRange.upperBound)))
            changes.deletions.append(id)
        } else {
            changes.updates.append(.init(id: id, activity: activity, minutes: minutes))
        }
        try checkDay(totalMinutes: changes.dayTotal(logged: logged))
        return changes
    }
}

/// Changes to the free-time entries of one day, worked out here and applied by the store.
public struct FreeTimeChanges: Hashable, Sendable {
    public struct Insert: Hashable, Sendable {
        public var activity: String
        public var minutes: Int
    }

    public struct Update: Hashable, Sendable {
        public var id: UUID
        public var activity: String
        public var minutes: Int
    }

    public var inserts: [Insert] = []
    public var updates: [Update] = []
    public var deletions: [UUID] = []

    public init() {}

    public var isEmpty: Bool { inserts.isEmpty && updates.isEmpty && deletions.isEmpty }

    /// Minutes logged for the day once the changes are applied to `logged`.
    public func dayTotal(logged: [FreeTimeEntrySnapshot]) -> Int {
        var minutes = Dictionary(logged.map { ($0.id, $0.minutes) }, uniquingKeysWith: { first, _ in first })
        for update in updates where minutes[update.id] != nil { minutes[update.id] = update.minutes }
        for id in deletions { minutes[id] = nil }
        return minutes.values.reduce(0, +) + inserts.reduce(0) { $0 + $1.minutes }
    }
}

/// How one activity counts and why.
public struct FreeTimeActivityRating: Codable, Hashable, Sendable, Identifiable {
    public enum Origin: String, Codable, Sendable {
        case user, claude
    }

    /// The activity as it was written when it was rated.
    public var activity: String
    public var rating: FreeTimeRating
    /// Claude's short reason; empty for the user's own ratings.
    public var reason: String
    public var origin: Origin
    public var updatedAt: Date

    public var id: String { FreeTimeLog.key(activity) }

    public init(activity: String, rating: FreeTimeRating, reason: String = "", origin: Origin, updatedAt: Date) {
        self.activity = activity
        self.rating = rating
        self.reason = reason
        self.origin = origin
        self.updatedAt = updatedAt
    }
}

/// Which activities count as productive, stored with the other preferences.
public struct FreeTimeProfile: Codable, Hashable, Sendable {
    public private(set) var ratings: [FreeTimeActivityRating]

    public static let ratingLimit = 300
    public static let reasonLimit = 200

    public init(ratings: [FreeTimeActivityRating] = []) {
        var seen = Set<String>()
        self.ratings = ratings.filter { seen.insert($0.id).inserted }
    }

    public func rating(for activity: String) -> FreeTimeActivityRating? {
        let key = FreeTimeLog.key(activity)
        return ratings.first { $0.id == key }
    }

    /// Rates an activity or changes its rating. Claude cannot change what the user decided.
    @discardableResult
    public mutating func rate(_ activity: String, as rating: FreeTimeRating, reason: String = "",
                              origin: FreeTimeActivityRating.Origin, now: Date) throws -> FreeTimeActivityRating {
        let activity = try FreeTimeLog.validatedActivity(activity)
        let reason = FreeTimeLog.collapsed(reason)
        guard reason.count <= Self.reasonLimit else {
            throw FreeTimeError("A reason may be at most \(Self.reasonLimit) characters.")
        }
        let new = FreeTimeActivityRating(activity: activity, rating: rating, reason: reason, origin: origin, updatedAt: now)
        if let index = ratings.firstIndex(where: { $0.id == new.id }) {
            let old = ratings[index]
            if old.origin == .user && origin == .claude {
                throw FreeTimeError("The user rated “\(old.activity)” as \(old.rating.title.lowercased()) themselves. Leave it out; they can change it in Free time.")
            }
            ratings[index] = new
        } else {
            guard ratings.count < Self.ratingLimit else {
                throw FreeTimeError("There are already \(Self.ratingLimit) rated activities. Remove some in Free time first.")
            }
            ratings.append(new)
        }
        return new
    }

    /// Forgets the rating, so Claude can rate the activity again.
    public mutating func removeRating(for activity: String) {
        let key = FreeTimeLog.key(activity)
        ratings.removeAll { $0.id == key }
    }

    // MARK: Codable (tolerant: a broken rating is dropped, the others are kept)

    private enum CodingKeys: String, CodingKey { case ratings }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let ratings = ((try? c.decodeIfPresent([Lossy<FreeTimeActivityRating>].self, forKey: .ratings)) ?? nil)?.compactMap(\.value) ?? []
        self.init(ratings: ratings)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ratings, forKey: .ratings)
    }
}

/// Minutes of free time by rating; `unrated` is time no one has rated yet.
public struct FreeTimeTotals: Hashable, Sendable {
    public var productive = 0
    public var neutral = 0
    public var unproductive = 0
    public var unrated = 0

    public init() {}

    public var total: Int { productive + neutral + unproductive + unrated }

    public subscript(rating: FreeTimeRating?) -> Int {
        get {
            switch rating {
            case .productive: productive
            case .neutral: neutral
            case .unproductive: unproductive
            case nil: unrated
            }
        }
        set {
            switch rating {
            case .productive: productive = newValue
            case .neutral: neutral = newValue
            case .unproductive: unproductive = newValue
            case nil: unrated = newValue
            }
        }
    }

    /// Share of the rated and unrated time, 0…1.
    public func share(_ rating: FreeTimeRating?) -> Double {
        total == 0 ? 0 : Double(self[rating]) / Double(total)
    }

    /// The order a stacked bar shows the time in: productive at the bottom, unrated on top.
    public static let order: [FreeTimeRating?] = [.productive, .neutral, .unproductive, nil]

    /// One part of a stacked bar, in minutes from the bottom.
    public struct Segment: Hashable, Sendable {
        public var rating: FreeTimeRating?
        public var start: Int
        public var end: Int
    }

    /// The parts that have time, stacked in `order`.
    public var segments: [Segment] {
        var start = 0
        return Self.order.compactMap { rating in
            let minutes = self[rating]
            guard minutes > 0 else { return nil }
            defer { start += minutes }
            return Segment(rating: rating, start: start, end: start + minutes)
        }
    }
}

/// A week of free time, Monday to Sunday: how much there was, how it counts, what it went to,
/// and the week before for comparison.
public struct FreeTimeWeek: Hashable, Sendable {
    public struct Activity: Identifiable, Hashable, Sendable {
        /// `FreeTimeLog.key` of the activity.
        public var id: String
        /// As the user wrote it last.
        public var title: String
        public var minutes: Int
        /// Days of the week it was logged on.
        public var days: Int
        public var rating: FreeTimeActivityRating?
    }

    public struct Day: Identifiable, Hashable, Sendable {
        public var day: Date
        public var totals: FreeTimeTotals
        public var entries: [FreeTimeEntrySnapshot]
        public var id: Date { day }
    }

    /// Monday.
    public var start: Date
    /// Monday to Sunday.
    public var days: [Day]
    public var totals: FreeTimeTotals
    /// Most time first.
    public var activities: [Activity]
    public var previous: FreeTimeTotals

    public var end: Date { days.last?.day ?? start }
    public var unrated: [Activity] { activities.filter { $0.rating == nil } }
    /// How the unproductive time compares with the week before; nil when nothing was logged then.
    public var unproductiveComparison: String? {
        guard previous.total > 0 else { return nil }
        let change = totals.unproductive - previous.unproductive
        if change == 0 { return "As much unproductive time as the week before." }
        return "\(FreeTimeLog.duration(abs(change))) \(change < 0 ? "less" : "more") unproductive time than the week before."
    }
    public var isEmpty: Bool { totals.total == 0 }

    /// Monday of the week that contains `date`, whatever the calendar's first weekday.
    public static func monday(of date: Date, calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day)
        return DayMath.addDays(-((weekday + 5) % 7), to: day, calendar: calendar)
    }

    public static func build(containing date: Date, entries: [FreeTimeEntrySnapshot], profile: FreeTimeProfile,
                             calendar: Calendar) -> FreeTimeWeek {
        let monday = monday(of: date, calendar: calendar)
        let keys = (0..<7).map { DayMath.dayKey(DayMath.addDays($0, to: monday, calendar: calendar), calendar: calendar) }
        let previousStart = DayMath.dayKey(DayMath.addDays(-7, to: monday, calendar: calendar), calendar: calendar)
        let ratings = Dictionary(profile.ratings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sorted = ordered(entries, calendar: calendar)

        var previous = FreeTimeTotals()
        var byDay: [String: [FreeTimeEntrySnapshot]] = [:]
        for (key, entry) in sorted {
            if keys.contains(key) {
                byDay[key, default: []].append(entry)
            } else if key >= previousStart && key < keys[0] {
                previous[ratings[FreeTimeLog.key(entry.activity)]?.rating] += entry.minutes
            }
        }

        var totals = FreeTimeTotals()
        var activities: [String: Activity] = [:]
        var order: [String] = []
        let days = keys.enumerated().map { index, key -> Day in
            var dayTotals = FreeTimeTotals()
            let dayEntries = byDay[key] ?? []
            var seenToday = Set<String>()
            for entry in dayEntries {
                let id = FreeTimeLog.key(entry.activity)
                let rating = ratings[id]
                dayTotals[rating?.rating] += entry.minutes
                if activities[id] == nil {
                    activities[id] = Activity(id: id, title: entry.activity, minutes: 0, days: 0, rating: rating)
                    order.append(id)
                }
                activities[id]?.title = entry.activity
                activities[id]?.minutes += entry.minutes
                if seenToday.insert(id).inserted { activities[id]?.days += 1 }
            }
            totals.productive += dayTotals.productive
            totals.neutral += dayTotals.neutral
            totals.unproductive += dayTotals.unproductive
            totals.unrated += dayTotals.unrated
            return Day(day: DayMath.addDays(index, to: monday, calendar: calendar), totals: dayTotals, entries: dayEntries)
        }
        let list = order.compactMap { activities[$0] }.sorted { $0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.id < $1.id }
        return FreeTimeWeek(start: monday, days: days, totals: totals, activities: list, previous: previous)
    }

    /// Entries with their day key, oldest first: by day, then when they were made, then id.
    /// The server sorts the mirrored entries the same way.
    static func ordered(_ entries: [FreeTimeEntrySnapshot], calendar: Calendar) -> [(String, FreeTimeEntrySnapshot)] {
        entries
            .map { (DayMath.dayKey($0.day, calendar: calendar), $0) }
            .sorted { a, b in
                if a.0 != b.0 { return a.0 < b.0 }
                if a.1.createdAt != b.1.createdAt { return a.1.createdAt < b.1.createdAt }
                return a.1.id.uuidString < b.1.id.uuidString
            }
    }
}
