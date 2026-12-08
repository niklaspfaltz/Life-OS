import Foundation

/// The evening reflection: what was planned today and whether it happened, the habits due
/// today, how much free time there was and what the user did with it. The answers become
/// the day's evening journal entry; done tasks and habits are ticked off on the way.
public struct EveningReview: Hashable, Sendable {
    public struct PlanItem: Identifiable, Hashable, Sendable {
        public var id: UUID
        public var title: String
        public var interval: DateInterval
        public var kind: TimeBlockKind
        public var taskID: UUID?
        /// The block's task was already completed.
        public var isDone: Bool
    }

    public struct HabitItem: Identifiable, Hashable, Sendable {
        public var id: UUID
        public var name: String
        public var isDone: Bool
    }

    public var day: Date
    public var plan: [PlanItem]
    public var habits: [HabitItem]
    /// Free time of the whole day within the active hours, after events and planned blocks.
    public var freeTime: [DateInterval]
    public var kind: DayAvailability.Kind
    /// Quick picks for "What did you do in your free time?".
    public var ideas: [ActivityIdea]

    public var freeMinutes: Int { Int(freeTime.reduce(0) { $0 + $1.duration } / 60) }

    public static let maxIdeas = 10

    public static func build(day: Date, events: [AgendaEvent], plannedBlocks: [PlannedBlock], tasks: [TaskSnapshot],
                             habits: [HabitSnapshot], profile: PlanningProfile, calendar: Calendar) -> EveningReview {
        let interval = DayMath.dayInterval(containing: day, calendar: calendar)
        let blocks = plannedBlocks
            .filter { $0.interval.start < interval.end && $0.interval.end > interval.start }
            .sorted { $0.interval.start != $1.interval.start ? $0.interval.start < $1.interval.start : $0.title < $1.title }
        let tasksByID = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let plan = blocks.filter { $0.kind != .break }.map { block in
            PlanItem(id: block.id, title: block.title, interval: block.interval, kind: block.kind, taskID: block.taskID,
                     isDone: block.taskID.flatMap { tasksByID[$0]?.isCompleted } ?? false)
        }
        let dueHabits = habits
            .filter { !$0.isArchived && $0.schedule.isScheduled(on: day, calendar: calendar) }
            .sorted { $0.name < $1.name }
            .map { HabitItem(id: $0.id, name: $0.name, isDone: HabitStreakCalculator.isSatisfied($0, on: day, calendar: calendar)) }
        let availability = AvailabilityCalculator.day(day, events: events, extraBusy: blocks.map(\.interval), rules: profile.rules,
                                                      activeHours: profile.activeHours, now: nil, calendar: calendar)
        return EveningReview(day: calendar.startOfDay(for: day), plan: plan, habits: dueHabits, freeTime: availability.free,
                             kind: availability.kind, ideas: quickPicks(profile: profile))
    }

    /// Ideas the user plans often first, then their own, then the built-in ones; never the
    /// ones they turned down.
    public static func quickPicks(profile: PlanningProfile) -> [ActivityIdea] {
        var result: [ActivityIdea] = []
        func add(_ idea: ActivityIdea) {
            guard result.count < maxIdeas, !profile.notInterested.contains(idea.id), !result.contains(where: { $0.id == idea.id }) else { return }
            result.append(idea)
        }
        let often = profile.planned.filter { $0.value > 0 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        for (id, _) in often { if let idea = profile.idea(id) { add(idea) } }
        profile.customIdeas.forEach(add)
        ActivityIdea.builtIn.forEach(add)
        return result
    }
}

/// What the user answered in the evening reflection.
public struct EveningReviewAnswers: Hashable, Sendable {
    public var done: Set<UUID>
    public var notDone: Set<UUID>
    public var habitsDone: Set<UUID>
    /// What they did in their free time: titles of ideas or their own words, in order.
    public var freeTime: [String]
    public var highlight: String
    public var change: String
    public var mood: Mood?
    public var gratitude: [String]

    public init(done: Set<UUID> = [], notDone: Set<UUID> = [], habitsDone: Set<UUID> = [], freeTime: [String] = [],
                highlight: String = "", change: String = "", mood: Mood? = nil, gratitude: [String] = []) {
        self.done = done
        self.notDone = notDone
        self.habitsDone = habitsDone
        self.freeTime = freeTime
        self.highlight = highlight
        self.change = change
        self.mood = mood
        self.gratitude = gratitude
    }

    /// Adds an activity once, ignoring case, accents and blank input.
    public mutating func addFreeTime(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !freeTime.contains(where: { EventClassifier.fold($0) == EventClassifier.fold(trimmed) }) else { return }
        freeTime.append(trimmed)
    }

    public mutating func removeFreeTime(_ title: String) {
        freeTime.removeAll { EventClassifier.fold($0) == EventClassifier.fold(title) }
    }

    public var isEmpty: Bool {
        done.isEmpty && notDone.isEmpty && habitsDone.isEmpty && freeTime.isEmpty && mood == nil
            && highlight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && change.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && gratitude.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

/// Turns the reflection into journal text and into the changes to apply.
public enum EveningReviewComposer {
    public static let title = "Evening reflection"
    public static let tag = "reflection"

    /// The entry's text: the highlight in the user's words, then what they did.
    public static func body(_ review: EveningReview, _ answers: EveningReviewAnswers) -> String {
        var parts: [String] = []
        let highlight = answers.highlight.trimmingCharacters(in: .whitespacesAndNewlines)
        if !highlight.isEmpty { parts.append(highlight) }
        var lines: [String] = []
        if !answers.freeTime.isEmpty { lines.append("Free time: " + answers.freeTime.joined(separator: ", ") + ".") }
        let done = review.plan.filter { answers.done.contains($0.id) || ($0.isDone && !answers.notDone.contains($0.id)) }.map(\.title)
            + review.habits.filter { answers.habitsDone.contains($0.id) || $0.isDone }.map(\.name)
        if !done.isEmpty { lines.append("Done: " + done.joined(separator: ", ") + ".") }
        let notDone = review.plan.filter { answers.notDone.contains($0.id) }.map(\.title)
        if !notDone.isEmpty { lines.append("Not done: " + notDone.joined(separator: ", ") + ".") }
        if !lines.isEmpty { parts.append(lines.joined(separator: "\n")) }
        return parts.joined(separator: "\n\n")
    }

    /// Tasks to complete: done plan items with a task that is still open.
    public static func tasksToComplete(_ review: EveningReview, _ answers: EveningReviewAnswers) -> [UUID] {
        review.plan.filter { answers.done.contains($0.id) && !$0.isDone }.compactMap(\.taskID)
    }

    /// Habits to check off: chosen and not done yet.
    public static func habitsToCheck(_ review: EveningReview, _ answers: EveningReviewAnswers) -> [UUID] {
        review.habits.filter { answers.habitsDone.contains($0.id) && !$0.isDone }.map(\.id)
    }

    /// Ideas the user did, so they come up more often.
    public static func ideasDone(_ answers: EveningReviewAnswers, profile: PlanningProfile) -> [String] {
        answers.freeTime.compactMap { title in
            profile.allIdeas.first { EventClassifier.fold($0.title) == EventClassifier.fold(title) }?.id
        }
    }
}
