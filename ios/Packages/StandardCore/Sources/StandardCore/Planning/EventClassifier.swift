import Foundation

/// What a calendar entry means for the user's free time.
public enum TimeCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case work, school, vacation, holiday, appointment, flexible

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .work: "Work"
        case .school: "School or studies"
        case .vacation: "Holidays or time off"
        case .holiday: "Public holiday"
        case .appointment: "Appointment"
        case .flexible: "Doesn't block time"
        }
    }

    public var symbol: String {
        switch self {
        case .work: "briefcase"
        case .school: "graduationcap"
        case .vacation: "sun.max"
        case .holiday: "flag"
        case .appointment: "calendar"
        case .flexible: "calendar.badge.checkmark"
        }
    }

    /// Commitments: they take the time they cover, and the whole active day when all-day.
    public var isObligation: Bool { self == .work || self == .school }

    /// The day is free from work and school.
    public var freesTheDay: Bool { self == .vacation || self == .holiday }

    public var blocksTime: Bool { self == .work || self == .school || self == .appointment }
}

/// A user's (or Claude's) statement about what certain calendar entries mean,
/// e.g. "everything in the calendar ‘Dienstplan’ is work".
public struct AvailabilityRule: Codable, Hashable, Sendable, Identifiable {
    public enum Match: String, Codable, CaseIterable, Sendable {
        /// The entry's title contains the value.
        case title
        /// The entry is in the calendar with this name.
        case calendar
    }

    public enum Origin: String, Codable, Sendable { case user, claude }

    public var id: UUID
    public var match: Match
    public var value: String
    public var category: TimeCategory
    public var origin: Origin
    public var createdAt: Date

    public init(id: UUID = UUID(), match: Match, value: String, category: TimeCategory, origin: Origin, createdAt: Date) {
        self.id = id
        self.match = match
        self.value = value
        self.category = category
        self.origin = origin
        self.createdAt = createdAt
    }

    public static let maxValueLength = 80

    /// Whether the rule applies to an entry.
    public func matches(title: String, calendarName: String?) -> Bool {
        let needle = EventClassifier.fold(value)
        guard !needle.isEmpty else { return false }
        switch match {
        case .title: return EventClassifier.fold(title).contains(needle)
        case .calendar: return calendarName.map { EventClassifier.fold($0) == needle } ?? false
        }
    }

    /// One rule per kind of match and value; two values that only differ in case or accents are the same.
    public func sameTarget(as other: AvailabilityRule) -> Bool {
        match == other.match && EventClassifier.fold(value) == EventClassifier.fold(other.value)
    }

    public var summary: String {
        switch match {
        case .title: "Titles with “\(value)”"
        case .calendar: "Calendar “\(value)”"
        }
    }
}

/// How an entry got its category, so the user and Claude can see what is a guess.
public enum ClassificationSource: String, Codable, Sendable {
    case userRule, claudeRule, calendarName, keyword, markedFree, standard
}

public struct EventClassification: Hashable, Sendable {
    public var category: TimeCategory
    public var source: ClassificationSource
    public var ruleID: UUID?
}

/// Decides what a calendar entry means: the user's rules, then Claude's, then what the
/// calendar's name and the entry's title say, and otherwise a timed entry is an
/// appointment and an all-day entry does not block time.
public enum EventClassifier {
    public static func classify(_ event: AgendaEvent, rules: [AvailabilityRule]) -> EventClassification {
        if let rule = bestRule(for: event, in: rules) {
            return EventClassification(category: rule.category, source: rule.origin == .user ? .userRule : .claudeRule, ruleID: rule.id)
        }
        var result = builtIn(event)
        // A timed entry the calendar shows as "free" never blocks time, unless a rule says so.
        if event.showsAsFree == true, !event.isAllDay, result.category.blocksTime {
            result = EventClassification(category: .flexible, source: .markedFree)
        }
        return result
    }

    /// The user's rules beat Claude's; a title rule beats a calendar rule; a longer value beats a shorter one; newer beats older.
    static func bestRule(for event: AgendaEvent, in rules: [AvailabilityRule]) -> AvailabilityRule? {
        rules.filter { $0.matches(title: event.title, calendarName: event.calendarName) }.min { a, b in
            if a.origin != b.origin { return a.origin == .user }
            if a.match != b.match { return a.match == .title }
            let la = fold(a.value).count, lb = fold(b.value).count
            if la != lb { return la > lb }
            return a.createdAt > b.createdAt
        }
    }

    static func builtIn(_ event: AgendaEvent) -> EventClassification {
        let calendarName = event.calendarName.map(fold) ?? ""
        if isHolidayCalendar(calendarName) {
            // Holiday calendars also list observances such as Valentine's Day, which are ordinary days.
            if keywordMatch(event.title, in: observances) != nil { return EventClassification(category: .flexible, source: .calendarName) }
            return EventClassification(category: .holiday, source: .calendarName)
        }
        if let category = keywordCategory(event.title, isAllDay: event.isAllDay) {
            return EventClassification(category: category, source: .keyword)
        }
        if let category = keywordCategory(event.calendarName ?? "", isAllDay: event.isAllDay) {
            return EventClassification(category: category, source: .calendarName)
        }
        return EventClassification(category: event.isAllDay ? .flexible : .appointment, source: .standard)
    }

    static func isHolidayCalendar(_ folded: String) -> Bool {
        ["feiertag", "holiday", "jours feries", "festivos", "festivita"].contains { folded.contains($0) }
    }

    /// The category whose keyword matches best: a longer keyword is more specific.
    /// Only work and school keywords count for timed entries: a timed "Feriencamp" or
    /// "Birthday party" is something to attend, so it stays an appointment.
    static func keywordCategory(_ text: String, isAllDay: Bool) -> TimeCategory? {
        var best: (category: TimeCategory, length: Int, rank: Int)?
        for (rank, entry) in keywords.enumerated() where isAllDay || entry.category.isObligation {
            guard let length = keywordMatch(text, in: entry.words) else { continue }
            if best == nil || length > best!.length || (length == best!.length && rank < best!.rank) {
                best = (entry.category, length, rank)
            }
        }
        return best?.category
    }

    /// Length of the longest keyword found in `text`, or nil.
    ///
    /// A keyword of five or more letters also matches at the start or end of a word, which
    /// covers German compounds ("Sommerferien", "Frühschicht", "Urlaubstag").
    static func keywordMatch(_ text: String, in words: [String]) -> Int? {
        let folded = fold(text)
        let tokens = folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !tokens.isEmpty else { return nil }
        let joined = " " + tokens.joined(separator: " ") + " "
        var best: Int?
        for word in words {
            let matched: Bool
            if word.contains(" ") {
                matched = joined.contains(" " + word + " ")
            } else if word.count >= 5 {
                matched = tokens.contains { token in
                    !falseFriends.contains(token) && (token == word || token.hasPrefix(word) || token.hasSuffix(word))
                }
            } else {
                matched = tokens.contains(word)
            }
            if matched { best = max(best ?? 0, word.count) }
        }
        return best
    }

    /// Lowercase, without accents, ß as ss.
    public static func fold(_ text: String) -> String {
        TextSearch.normalize(text).replacingOccurrences(of: "ß", with: "ss")
    }

    /// Words that start or end like a keyword but mean something else.
    static let falseFriends: Set<String> = [
        "dienstag", "dienstags", "gottesdienst", "schulter", "schultern", "arbeitslos", "gartenarbeit", "hausarbeit",
    ]

    /// Checked in this order when two keywords are equally long.
    static let keywords: [(category: TimeCategory, words: [String])] = [
        (.holiday, ["feiertag", "public holiday", "bank holiday"]),
        (.vacation, ["ferien", "urlaub", "vacation", "holidays", "semesterferien", "betriebsferien", "bruckentag",
                     "frei", "day off", "days off", "freier tag", "freizeit", "time off", "off day", "pto"]),
        (.flexible, ["geburtstag", "birthday", "erinnerung", "reminder", "jahrestag", "anniversary", "namenstag"]),
        (.school, ["schule", "school", "unterricht", "vorlesung", "uni", "universitat", "university", "seminar",
                   "klausur", "prufung", "exam", "exams", "lecture", "lectures", "tutorium"]),
        (.work, ["arbeit", "work", "dienst", "schicht", "buro", "office", "homeoffice", "home office", "praktikum",
                 "job", "shift", "nachtdienst", "fruhdienst", "spatdienst", "fruhschicht", "spatschicht",
                 "nachtschicht", "werkstudent", "minijob", "nebenjob", "bereitschaft"]),
    ]

    /// Observances in holiday calendars that are not days off.
    static let observances = [
        "valentinstag", "valentine", "valentine's", "muttertag", "mother's day", "mothers day", "vatertag",
        "father's day", "fathers day", "halloween", "sommerzeit", "winterzeit", "zeitumstellung", "daylight saving",
        "rosenmontag", "weiberfastnacht", "fastnacht", "karneval", "aschermittwoch", "ash wednesday",
        "grundonnerstag", "palmsonntag", "karsamstag", "nikolaus", "martinstag", "erntedank", "volkstrauertag",
        "totensonntag", "advent", "patrick", "groundhog", "earth day", "black friday", "cyber monday",
        "april fools", "mardi gras", "carnival", "fruhlingsanfang", "sommeranfang", "herbstanfang", "winteranfang",
        "equinox", "solstice", "beginn", "anfang",
    ].map { fold($0).replacingOccurrences(of: "'", with: " ") }
}
