import Foundation

/// Something to do in free time, placed at a concrete time: an idea, a task, a habit, a goal,
/// or time to answer mail.
public struct DaySuggestion: Identifiable, Hashable, Sendable {
    /// `mail` is made on the device only; the suggestion itself is not shared with Claude (mail
    /// that waits reaches Claude only through the Mail module, off by default).
    public enum Kind: String, Codable, CaseIterable, Sendable { case activity, task, habit, goal, mail }

    /// "activity:run", "task:<uuid>", "habit:<uuid>", "goal:<uuid>", "mail:replies".
    public var id: String
    public var kind: Kind
    /// The idea id, or the UUID of the task, habit or goal.
    public var refID: String
    public var title: String
    public var symbol: String
    public var interval: DateInterval
    public var reason: String
    public var category: ActivityIdea.Category?

    public var minutes: Int { Int(interval.duration / 60) }
    /// Only ideas can be turned down for good; tasks, habits and goals are the user's own.
    public var canMarkNotInterested: Bool { kind == .activity }

    public static func id(_ kind: Kind, _ refID: String) -> String { "\(kind.rawValue):\(refID)" }

    /// The one mail suggestion of a day: the same id and title whatever waits, so "Not today"
    /// and a planned block still count when a message comes or goes.
    public static let mailRefID = "replies"
    public static let mailTitle = "Answer your mail"
}

/// Fills free time with things worth doing. Deterministic: the same inputs give the same
/// suggestions, and the daily rotation of ideas depends only on the day.
public enum DaySuggestionEngine {
    public static let maxSuggestions = 8
    /// Room left after each suggestion so the day does not fill up back to back.
    static let gapMinutes = 10
    static let maxTaskMinutes = 90

    public static func suggest(for availability: DayAvailability, tasks: [TaskSnapshot] = [], habits: [HabitSnapshot] = [],
                               goals: [GoalSnapshot] = [], plannedTaskIDs: Set<UUID> = [], plannedTitles: Set<String> = [],
                               profile: PlanningProfile, weather: IdeaWeather? = nil, mail: MailReplies? = nil,
                               calendar: Calendar, limit: Int = maxSuggestions) -> [DaySuggestion] {
        let day = availability.day
        let dayKey = DayMath.dayKey(day, calendar: calendar)
        var slots = availability.free
        var result: [DaySuggestion] = []
        let lateStart = availability.isFreeDay ? 10 * 60 : nil

        func skipped(_ kind: DaySuggestion.Kind, _ refID: String) -> Bool {
            profile.isSkipped(DaySuggestion.id(kind, refID), on: dayKey)
        }
        // Blocks of the day's plan with the same title: the suggestion was planned already.
        func planned(_ title: String) -> Bool { plannedTitles.contains(EventClassifier.fold(title)) }

        // 1. Open tasks that matter now.
        if profile.suggestTasks {
            var ranked: [(task: TaskSnapshot, score: TaskScore)] = []
            for task in tasks where !task.isCompleted && !plannedTaskIDs.contains(task.id) {
                guard !task.isScheduled(on: day, calendar: calendar), !skipped(.task, task.id.uuidString), !planned(task.title),
                      task.hasStarted(on: day, calendar: calendar) else { continue }
                let score = taskScore(task, day: day, freeDay: availability.isFreeDay, calendar: calendar)
                if score.value >= 10 { ranked.append((task, score)) }
            }
            ranked.sort { a, b in a.score.value != b.score.value ? a.score.value > b.score.value : a.task.title < b.task.title }
            let maxTasks = availability.freeMinutes >= 240 ? 3 : 2
            var placed = 0
            for (task, score) in ranked where placed < maxTasks {
                let minutes = min(max(task.estimatedMinutes ?? 30, 15), maxTaskMinutes)
                guard let interval = place(minutes: minutes, times: [], notBefore: lateStart, in: &slots, calendar: calendar) else { continue }
                result.append(DaySuggestion(id: DaySuggestion.id(.task, task.id.uuidString), kind: .task, refID: task.id.uuidString,
                                            title: task.title, symbol: "checklist", interval: interval, reason: score.reason))
                placed += 1
            }
        }

        // 2. Time to answer mail that waits for a reply.
        if profile.suggestMail, let mail, !mail.isEmpty, !skipped(.mail, DaySuggestion.mailRefID), !planned(DaySuggestion.mailTitle),
           let interval = place(minutes: mail.minutes, times: [], notBefore: nil, in: &slots, calendar: calendar) {
            result.append(DaySuggestion(id: DaySuggestion.id(.mail, DaySuggestion.mailRefID), kind: .mail, refID: DaySuggestion.mailRefID,
                                        title: DaySuggestion.mailTitle, symbol: "envelope", interval: interval, reason: mail.reason))
        }

        // 3. Habits due today and not done yet.
        var placedHabits = 0
        for habit in habits.sorted(by: { $0.name < $1.name }) where placedHabits < 2 {
            guard !habit.isArchived, habit.schedule.isScheduled(on: day, calendar: calendar),
                  !HabitStreakCalculator.isSatisfied(habit, on: day, calendar: calendar),
                  !skipped(.habit, habit.id.uuidString), !planned(habit.name) else { continue }
            let times: [ActivityIdea.TimeOfDay] = switch habit.routine {
            case .morning: [.morning]
            case .evening: [.evening]
            case .anytime: []
            }
            let minutes = profile.minutes(forHabit: habit.id)
            guard let interval = place(minutes: minutes, times: times, notBefore: nil, in: &slots, calendar: calendar)
                ?? place(minutes: minutes, times: [], notBefore: nil, in: &slots, calendar: calendar) else { continue }
            let streak = HabitStreakCalculator.streak(for: habit, today: day, calendar: calendar)
            let reason = streak.current > 1
                ? "Keeps your streak of \(streak.current) \(streak.unit == .weeks ? "weeks" : "days") going"
                : "On your habit list for today"
            result.append(DaySuggestion(id: DaySuggestion.id(.habit, habit.id.uuidString), kind: .habit, refID: habit.id.uuidString,
                                        title: habit.name, symbol: "repeat", interval: interval, reason: reason))
            placedHabits += 1
        }

        // 4. One step towards a goal, when there is time for it.
        let unplannedGoals = goals.filter { !planned(goalTitle($0)) }
        if availability.freeMinutes >= 60, let goal = nextGoal(unplannedGoals, day: day, calendar: calendar, skipped: { skipped(.goal, $0) }),
           let interval = place(minutes: 30, times: [], notBefore: lateStart, in: &slots, calendar: calendar) {
            let reason: String
            if let deadline = goal.deadline {
                let days = DayMath.daysBetween(day, deadline, calendar: calendar)
                reason = days == 0 ? "Deadline today" : days == 1 ? "Deadline tomorrow" : "Deadline in \(days) days"
            } else {
                reason = "\(Int((goal.progress * 100).rounded())) % done"
            }
            result.append(DaySuggestion(id: DaySuggestion.id(.goal, goal.id.uuidString), kind: .goal, refID: goal.id.uuidString,
                                        title: goalTitle(goal), symbol: "target", interval: interval, reason: reason))
        }

        // 5. Ideas for the rest of the free time, at most one per category.
        let weekday = calendar.component(.weekday, from: day)
        var ideas: [(idea: ActivityIdea, score: Int)] = []
        for idea in profile.allIdeas where !profile.notInterested.contains(idea.id) && !skipped(.activity, idea.id) && !planned(idea.title) {
            guard !idea.freeDaysOnly || availability.isFreeDay else { continue }
            if let weekdays = idea.weekdays, !weekdays.contains(weekday) { continue }
            let mild = weather?.isMild(dayKey: dayKey) ?? false
            ideas.append((idea, ideaScore(idea, dayKey: dayKey, freeDay: availability.isFreeDay, profile: profile, mildDay: mild)))
        }
        ideas.sort { a, b in a.score != b.score ? a.score > b.score : a.idea.id < b.idea.id }
        let maxIdeas = availability.isFreeDay ? 4 : 3
        var categories = Set<ActivityIdea.Category>()
        for (idea, _) in ideas where categories.count < maxIdeas && !categories.contains(idea.category) {
            let before = slots
            guard let interval = place(minutes: idea.minutes, times: idea.times, notBefore: nil, in: &slots, calendar: calendar) else { continue }
            // Not outside into the rain: the time goes back to the other ideas.
            if idea.isOutdoor, weather?.isWet(interval) == true {
                slots = before
                continue
            }
            let slot = before.first { $0.start <= interval.start && interval.end <= $0.end }
            result.append(DaySuggestion(id: DaySuggestion.id(.activity, idea.id), kind: .activity, refID: idea.id, title: idea.title,
                                        symbol: idea.symbol, interval: interval,
                                        reason: ideaReason(idea, availability: availability, profile: profile, slot: slot, interval: interval,
                                                           weather: weather, calendar: calendar),
                                        category: idea.category))
            categories.insert(idea.category)
        }

        return Array(result.sorted { $0.interval.start != $1.interval.start ? $0.interval.start < $1.interval.start : $0.id < $1.id }
            .prefix(limit))
    }

    /// What a goal suggestion is called (and what its block in the plan is called).
    public static func goalTitle(_ goal: GoalSnapshot) -> String { "Work on “\(goal.title)”" }

    // MARK: Scoring

    struct TaskScore { var value: Int; var reason: String }

    static func taskScore(_ task: TaskSnapshot, day: Date, freeDay: Bool, calendar: Calendar) -> TaskScore {
        var value = 0
        var reasons: [String] = []
        // Inside its time frame and not due yet: a good day for it, more so near the end.
        if task.notBefore != nil, task.isInWindow(on: day, calendar: calendar),
           let due = task.dueDate, DayMath.daysBetween(day, due, calendar: calendar) > 3 {
            value += 10
            reasons.append("In its time frame")
        }
        if let due = task.dueDate {
            let days = DayMath.daysBetween(day, due, calendar: calendar)
            if days < 0 {
                value += 50
                reasons.append("Overdue")
            } else if days == 0 {
                value += 40
                reasons.append("Due today")
            } else if days <= 3 {
                value += 15
                reasons.append(days == 1 ? "Due tomorrow" : "Due in \(days) days")
            }
        }
        switch task.priority {
        case .high:
            value += 20
            reasons.append("High priority")
        case .medium:
            value += 10
            reasons.append("Medium priority")
        case .low: value += 5
        case .none: break
        }
        if freeDay { value -= 15 }
        return TaskScore(value: value, reason: reasons.isEmpty ? "Open task" : reasons.joined(separator: " · "))
    }

    static func ideaScore(_ idea: ActivityIdea, dayKey: String, freeDay: Bool, profile: PlanningProfile, mildDay: Bool = false) -> Int {
        var score = 10
        score += min((profile.planned[idea.id] ?? 0) * 5, 20)
        // The user's and Claude's own ideas were added on purpose: they win against the built-in ones.
        if idea.origin != .builtIn { score += 25 }
        if idea.freeDaysOnly && freeDay { score += 8 }
        // What the user wants their days to be about (chosen at the start).
        if profile.focusCategories.contains(idea.category) { score += 12 }
        // A mild day draws people outside.
        if mildDay && idea.isOutdoor { score += 8 }
        score += Int(fnv1a("\(dayKey)|\(idea.id)") % 21)
        return score
    }

    static func ideaReason(_ idea: ActivityIdea, availability: DayAvailability, profile: PlanningProfile, slot: DateInterval?,
                           interval: DateInterval? = nil, weather: IdeaWeather? = nil, calendar: Calendar) -> String {
        if idea.origin == .claude { return "Suggested by Claude" }
        if idea.origin == .user { return "One of your ideas" }
        if (profile.planned[idea.id] ?? 0) >= 2 { return "You often plan this" }
        if let weather, let interval {
            let dayKey = DayMath.dayKey(interval.start, calendar: calendar)
            if idea.isOutdoor, weather.isMild(dayKey: dayKey), !weather.isWet(interval) { return "Dry and mild outside" }
            if !idea.isOutdoor, weather.isWet(interval) { return "Rain outside: good time for this" }
        }
        if let focus = profile.focus(for: idea) { return "Fits your focus: \(focus.title)" }
        if idea.freeDaysOnly { return "\(availability.kind.title): time for something bigger" }
        if let slot { return "Free until \(ActiveHours.clock(DayMath.minutesSinceMidnight(slot.end, calendar: calendar)))" }
        return "Fits your free time"
    }

    static func nextGoal(_ goals: [GoalSnapshot], day: Date, calendar: Calendar, skipped: (String) -> Bool) -> GoalSnapshot? {
        goals
            .filter { $0.completedAt == nil && $0.progress < 1 && !skipped($0.id.uuidString) }
            .filter { $0.deadline.map { calendar.startOfDay(for: $0) >= calendar.startOfDay(for: day) } ?? true }
            .min { a, b in
                switch (a.deadline, b.deadline) {
                case let (x?, y?) where x != y: return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.progress != b.progress ? a.progress < b.progress : a.title < b.title
                }
            }
    }

    /// 32-bit FNV-1a: a stable hash (Swift's `hashValue` changes between launches).
    static func fnv1a(_ text: String) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        for byte in text.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return hash
    }

    // MARK: Placement

    /// The earliest start in `slots` that leaves `minutes` of time and lies in one of `times`
    /// (any time when empty), from `notBefore` (minutes since midnight) on when that is possible.
    /// The chosen time and a short gap after it are taken out of `slots`.
    static func place(minutes: Int, times: [ActivityIdea.TimeOfDay], notBefore: Int?, in slots: inout [DateInterval],
                      calendar: Calendar) -> DateInterval? {
        guard let best = (notBefore.flatMap { earliestStart(minutes: minutes, times: times, from: $0, in: slots, calendar: calendar) })
            ?? earliestStart(minutes: minutes, times: times, from: 0, in: slots, calendar: calendar) else { return nil }
        let taken = DateInterval(start: best.start, end: best.end.addingTimeInterval(TimeInterval(gapMinutes * 60)))
        slots = slots.flatMap { subtract(taken, from: $0) }
        return best
    }

    private static func earliestStart(minutes: Int, times: [ActivityIdea.TimeOfDay], from earliest: Int, in slots: [DateInterval],
                                      calendar: Calendar) -> DateInterval? {
        let needed = TimeInterval(minutes * 60)
        let ranges = times.isEmpty ? [0..<(24 * 60)] : times.map(\.range)
        // Slots are in order, so the first slot with room holds the earliest start.
        for slot in slots {
            var best: DateInterval?
            for range in ranges {
                let lower = max(range.lowerBound, earliest)
                guard lower < range.upperBound else { continue }
                let rangeStart = DayMath.date(on: slot.start, minutesSinceMidnight: lower, calendar: calendar)
                let rangeEnd = DayMath.date(on: slot.start, minutesSinceMidnight: range.upperBound, calendar: calendar)
                let start = DayPlanner.align(max(slot.start, rangeStart), granularity: 5, calendar: calendar)
                guard start < rangeEnd, start.addingTimeInterval(needed) <= slot.end else { continue }
                if best.map({ start < $0.start }) ?? true { best = DateInterval(start: start, duration: needed) }
            }
            if let best { return best }
        }
        return nil
    }

    static func subtract(_ taken: DateInterval, from slot: DateInterval) -> [DateInterval] {
        guard taken.start < slot.end, slot.start < taken.end else { return [slot] }
        let minimum = TimeInterval(AvailabilityCalculator.minimumSlotMinutes * 60)
        var pieces: [DateInterval] = []
        if taken.start > slot.start { pieces.append(DateInterval(start: slot.start, end: taken.start)) }
        if taken.end < slot.end { pieces.append(DateInterval(start: taken.end, end: slot.end)) }
        return pieces.filter { $0.duration >= minimum }
    }
}
