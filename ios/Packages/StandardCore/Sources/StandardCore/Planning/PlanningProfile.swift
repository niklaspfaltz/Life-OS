import Foundation

public struct PlanningError: Error, Equatable, Sendable, LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// The user's day-planning preferences: what calendar entries mean, which ideas they like or
/// do not want, and when the morning planner appears. Stored with the other preferences.
public struct PlanningProfile: Codable, Hashable, Sendable {
    public var rules: [AvailabilityRule]
    public var customIdeas: [ActivityIdea]
    /// Ideas the user does not want suggested (idea ids).
    public var notInterested: Set<String>
    /// Suggestions skipped for one day: suggestion id → day key.
    public var notToday: [String: String]
    /// How often the user planned an idea; planned ideas come up more often.
    public var planned: [String: Int]
    public var activeHours: ActiveHours
    /// Show the day planner the first time the app opens in the morning.
    public var morningPlanner: Bool
    /// …until this time (minutes since midnight).
    public var morningPlannerUntil: Int
    /// Suggest open tasks for free time.
    public var suggestTasks: Bool
    /// Suggest time to answer mail that waits for a reply (only with a mailbox connected; worked
    /// out on the device; Claude sees mail only with the Mail module allowed).
    public var suggestMail: Bool
    public var habitMinutes: [String: Int] = [:]

    public func minutes(forHabit id: UUID) -> Int {
        min(240, max(1, habitMinutes[id.uuidString] ?? 15))
    }
    /// What the user's days should be about (`LifeFocus`); ideas of those kinds come first.
    public var focuses: [LifeFocus]

    public init(rules: [AvailabilityRule] = [], customIdeas: [ActivityIdea] = [], notInterested: Set<String> = [],
                notToday: [String: String] = [:], planned: [String: Int] = [:], activeHours: ActiveHours = .standard,
                morningPlanner: Bool = true, morningPlannerUntil: Int = 12 * 60, suggestTasks: Bool = true,
                suggestMail: Bool = true, focuses: [LifeFocus] = []) {
        self.rules = rules
        self.customIdeas = customIdeas
        self.notInterested = notInterested
        self.notToday = notToday
        self.planned = planned
        self.activeHours = activeHours
        self.morningPlanner = morningPlanner
        self.morningPlannerUntil = min(max(morningPlannerUntil, 5 * 60), 23 * 60)
        self.suggestTasks = suggestTasks
        self.suggestMail = suggestMail
        var seen = Set<LifeFocus>()
        self.focuses = Array(focuses.filter { seen.insert($0).inserted }.prefix(LifeFocus.limit))
    }

    // MARK: Ideas

    public var allIdeas: [ActivityIdea] { ActivityIdea.builtIn + customIdeas }

    public func idea(_ id: String) -> ActivityIdea? { allIdeas.first { $0.id == id } }

    public var dislikedIdeas: [ActivityIdea] { allIdeas.filter { notInterested.contains($0.id) } }

    @discardableResult
    public mutating func addIdea(title: String, minutes: Int, category: ActivityIdea.Category, times: [ActivityIdea.TimeOfDay] = [],
                                 freeDaysOnly: Bool = false, origin: ActivityIdea.Origin,
                                 id: String = "idea-" + UUID().uuidString) throws -> ActivityIdea {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw PlanningError("Give the idea a title.") }
        guard title.count <= ActivityIdea.titleLimit else {
            throw PlanningError("The title may be at most \(ActivityIdea.titleLimit) characters.")
        }
        guard ActivityIdea.minutesRange.contains(minutes) else {
            throw PlanningError("An idea takes between \(ActivityIdea.minutesRange.lowerBound) and \(ActivityIdea.minutesRange.upperBound) minutes.")
        }
        guard customIdeas.count < ActivityIdea.customLimit else {
            throw PlanningError("There are already \(ActivityIdea.customLimit) own ideas. Remove one in Settings first.")
        }
        let folded = EventClassifier.fold(title)
        if let existing = allIdeas.first(where: { EventClassifier.fold($0.title) == folded }) {
            throw PlanningError("There is already an idea called “\(existing.title)”.")
        }
        var uniqueTimes: [ActivityIdea.TimeOfDay] = []
        for time in ActivityIdea.TimeOfDay.allCases where times.contains(time) { uniqueTimes.append(time) }
        let idea = ActivityIdea(id: id, title: title, symbol: category.symbol, minutes: minutes, category: category,
                                times: uniqueTimes, freeDaysOnly: freeDaysOnly, origin: origin)
        customIdeas.append(idea)
        return idea
    }

    public mutating func removeIdea(_ id: String) {
        customIdeas.removeAll { $0.id == id }
        notInterested.remove(id)
        planned[id] = nil
    }

    public mutating func markNotInterested(_ ideaID: String) { notInterested.insert(ideaID) }

    public mutating func restoreInterest(_ ideaID: String) { notInterested.remove(ideaID) }

    public mutating func notePlanned(_ ideaID: String) { planned[ideaID, default: 0] += 1 }

    /// Hides a suggestion until the end of `dayKey`. Skips of earlier days are dropped.
    public mutating func skip(_ suggestionID: String, on dayKey: String) {
        notToday = notToday.filter { $0.value >= dayKey }
        notToday[suggestionID] = dayKey
    }

    public func isSkipped(_ suggestionID: String, on dayKey: String) -> Bool { notToday[suggestionID] == dayKey }

    // MARK: Rules

    /// Adds a rule or changes the category of the rule with the same match and value.
    /// Claude cannot change a rule the user made.
    @discardableResult
    public mutating func setRule(match: AvailabilityRule.Match, value: String, category: TimeCategory,
                                 origin: AvailabilityRule.Origin, now: Date, id: UUID = UUID()) throws -> AvailabilityRule {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw PlanningError("Name the title or calendar the rule is about.") }
        guard value.count <= AvailabilityRule.maxValueLength else {
            throw PlanningError("The value may be at most \(AvailabilityRule.maxValueLength) characters.")
        }
        var rule = AvailabilityRule(id: id, match: match, value: value, category: category, origin: origin, createdAt: now)
        if let index = rules.firstIndex(where: { $0.sameTarget(as: rule) }) {
            if rules[index].origin == .user && origin == .claude {
                throw PlanningError("The user already decided what “\(rules[index].value)” means (\(rules[index].category.title)). They can change it in Settings → Planner.")
            }
            rule.id = rules[index].id
            rules[index] = rule
        } else {
            rules.append(rule)
        }
        return rule
    }

    public mutating func removeRule(_ id: UUID) { rules.removeAll { $0.id == id } }

    // MARK: Codable (tolerant: unknown or broken parts fall back to their defaults)

    private enum CodingKeys: String, CodingKey {
        case rules, customIdeas, notInterested, notToday, planned, activeHours, morningPlanner, morningPlannerUntil, suggestTasks
        case focuses, suggestMail, habitMinutes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PlanningProfile()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        let rules = ((try? c.decodeIfPresent([Lossy<AvailabilityRule>].self, forKey: .rules)) ?? nil)?.compactMap(\.value) ?? []
        let ideas = ((try? c.decodeIfPresent([Lossy<ActivityIdea>].self, forKey: .customIdeas)) ?? nil)?.compactMap(\.value) ?? []
        // A focus added by a later version is dropped here, not the whole list.
        let focuses = ((try? c.decodeIfPresent([Lossy<LifeFocus>].self, forKey: .focuses)) ?? nil)?.compactMap(\.value) ?? []
        self.init(rules: rules, customIdeas: ideas, notInterested: value(.notInterested, defaults.notInterested),
                  notToday: value(.notToday, defaults.notToday), planned: value(.planned, defaults.planned),
                  activeHours: value(.activeHours, defaults.activeHours), morningPlanner: value(.morningPlanner, defaults.morningPlanner),
                  morningPlannerUntil: value(.morningPlannerUntil, defaults.morningPlannerUntil),
                  suggestTasks: value(.suggestTasks, defaults.suggestTasks), suggestMail: value(.suggestMail, defaults.suggestMail),
                  focuses: focuses)
        habitMinutes = value(.habitMinutes, [:])
    }
}

/// Decodes an element or nothing, so one broken entry does not lose the others.
struct Lossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}
