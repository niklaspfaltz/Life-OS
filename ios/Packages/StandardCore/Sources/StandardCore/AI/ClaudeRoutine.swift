import Foundation

/// The user's own Claude checking in by itself, in the morning and in the evening. Life OS
/// cannot start Claude; the user's Claude account can, as scheduled tasks that run in the cloud
/// with the Life OS connector. Life OS keeps the times and the steps and writes the message the
/// user pastes into Claude. Every step only proposes, drafts or rates: day plans wait for the
/// user's approval, mail drafts wait for the user to send them, and nothing is deleted.
public struct ClaudeRoutine: Codable, Hashable, Sendable {
    public enum Run: String, Codable, CaseIterable, Sendable, Identifiable {
        case morning, evening

        public var id: String { rawValue }
        public var title: String { self == .morning ? "Morning" : "Evening" }
        /// The scheduled task's name in Claude.
        public var taskName: String { self == .morning ? "Life OS morning" : "Life OS evening" }
    }

    public enum Step: String, Codable, CaseIterable, Sendable, Identifiable {
        case planToday, draftReplies, rateFreeTime, planTomorrow

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .planToday: "Plan my day"
            case .draftReplies: "Draft replies to mail"
            case .rateFreeTime: "Rate my free time"
            case .planTomorrow: "Plan tomorrow"
            }
        }

        public var detail: String {
            switch self {
            case .planToday: "A plan with your tasks and ideas in your free time, for you to approve."
            case .draftReplies: "Short replies to mail that waits, under Drafts to check. You send them."
            case .rateFreeTime: "Productive, neutral or unproductive for what you logged. Your own ratings stay."
            case .planTomorrow: "Tomorrow's plan the evening before, for you to approve."
            }
        }

        /// The runs the step can be part of.
        public var runs: [Run] {
            switch self {
            case .planToday: [.morning]
            case .draftReplies: [.morning, .evening]
            case .rateFreeTime, .planTomorrow: [.evening]
            }
        }

        /// Modules Claude needs with read & write for the step; without them a run skips it.
        public var modules: [AIModule] {
            switch self {
            case .planToday, .planTomorrow: [.planner]
            case .draftReplies: [.mail]
            case .rateFreeTime: [.freeTime]
            }
        }
    }

    /// Minutes after midnight.
    public var morningMinutes: Int
    public var eveningMinutes: Int
    public var morning: Set<Step>
    public var evening: Set<Step>
    /// The message last copied for Claude, to tell when it no longer matches the settings.
    public var copiedMessage: String?
    public var copiedAt: Date?

    public static let morningRange = (4 * 60)...(12 * 60)
    public static let eveningRange = (16 * 60)...(23 * 60 + 30)
    /// Drafts Claude may write in one run.
    public static let draftsPerRun = 5

    public init(morningMinutes: Int = 7 * 60, eveningMinutes: Int = 21 * 60 + 30,
                morning: Set<Step> = [.planToday, .draftReplies], evening: Set<Step> = [.rateFreeTime],
                copiedMessage: String? = nil, copiedAt: Date? = nil) {
        self.morningMinutes = min(max(morningMinutes, Self.morningRange.lowerBound), Self.morningRange.upperBound)
        self.eveningMinutes = min(max(eveningMinutes, Self.eveningRange.lowerBound), Self.eveningRange.upperBound)
        self.morning = morning.filter { $0.runs.contains(.morning) }
        self.evening = evening.filter { $0.runs.contains(.evening) }
        self.copiedMessage = copiedMessage
        self.copiedAt = copiedAt
    }

    public func minutes(for run: Run) -> Int { run == .morning ? morningMinutes : eveningMinutes }

    public mutating func setMinutes(_ minutes: Int, for run: Run) {
        let range = run == .morning ? Self.morningRange : Self.eveningRange
        let clamped = min(max(minutes, range.lowerBound), range.upperBound)
        if run == .morning { morningMinutes = clamped } else { eveningMinutes = clamped }
    }

    /// The run's steps in a fixed order.
    public func steps(in run: Run) -> [Step] {
        let chosen = run == .morning ? morning : evening
        return Step.allCases.filter { chosen.contains($0) }
    }

    public func contains(_ step: Step, in run: Run) -> Bool { (run == .morning ? morning : evening).contains(step) }

    /// Turns a step on or off in a run; a step that does not belong to the run is ignored.
    public mutating func set(_ step: Step, in run: Run, on: Bool) {
        guard step.runs.contains(run) else { return }
        if run == .morning {
            if on { morning.insert(step) } else { morning.remove(step) }
        } else {
            if on { evening.insert(step) } else { evening.remove(step) }
        }
    }

    /// Runs with at least one step: one scheduled task each.
    public var runs: [Run] { Run.allCases.filter { !steps(in: $0).isEmpty } }

    /// Modules a step needs that Claude may not read and write now.
    public func missingAccess(for step: Step, permissions: ClaudePermissions) -> [AIModule] {
        step.modules.filter { permissions.level(for: $0) != .readWrite }
    }

    // MARK: The message for Claude

    /// What the user pastes into Claude: it asks Claude to set up one scheduled task per run,
    /// each with the run's instructions as its prompt. Nil when no step is chosen.
    public func setupMessage(timeZone: TimeZone) -> String? {
        let runs = self.runs
        guard !runs.isEmpty else { return nil }
        var text = runs.count == 1
            ? "Please set up a scheduled task for me. It uses my Life OS connector:\n"
            : "Please set up these scheduled tasks for me. They use my Life OS connector:\n"
        for run in runs {
            text += "• “\(run.taskName)”, every day at \(ActiveHours.clock(minutes(for: run)))\n"
        }
        text += "The times are in my time zone, \(timeZone.identifier). "
        text += runs.count == 1
            ? "Use the instructions below as the task's prompt, word for word."
            : "Use each task's instructions below as its prompt, word for word."
        for run in runs {
            text += "\n\nInstructions for “\(run.taskName)”:\n\n" + instructions(for: run)
        }
        return text
    }

    /// The prompt of one scheduled task. Each run starts without memory, so it says everything.
    public func instructions(for run: Run) -> String {
        var text = "This is my Life OS \(run == .morning ? "morning" : "evening") routine. It runs on its own while I am not "
            + "watching, so do not ask me anything: decide, or leave out what you cannot decide. Use the tools of the Life OS "
            + "connector. Life OS applies your changes on my phone, and day plans wait there for my approval."
        text += run == .morning
            ? "\n\nFirst call get_day_context for today."
            : "\n\nFirst call get_day_context with days 2, for today and tomorrow."
        text += " If it says that the shared days run out or that the data may be out of date, do less and say so at the end."
        for (index, step) in steps(in: run).enumerated() {
            text += "\n\n\(index + 1). " + Self.instruction(step)
        }
        if run == .evening {
            text += "\n\nIf Focus is available, call get_focus_history with days 1. Group today's sessions by taskId "
                + "and sum focusedSeconds per task. Look up titles only with Tasks access. For sessions without a taskId, "
                + "group by label and call these focus activities. Summarise tracked minutes per task and activity. Do not count planned time or invent time for untracked tasks. "
                + "Say when the history is incomplete. Leave unlogged time unrated. The device also accounts for sleep and travel locally."
        }
        text += "\n\nLeave out a step whose tools are not available: I may have turned that access off. Never delete anything or "
            + "ask for a deletion, and never change Apple Calendar entries. End with a short summary of what you did."
        return text
    }

    static func instruction(_ step: Step) -> String {
        switch step {
        case .planToday:
            "Plan my day. Call get_daily_plan for today. If there is no plan yet, propose one with create_daily_plan: plan "
                + "around my calendar entries and leave them as they are; put open tasks that are due today or overdue (get_tasks with view \"today\" and with "
                + "view \"overdue\") and fitting suggestions from get_day_context into my free time; leave short breaks; stay "
                + "within my active hours, and plan nothing that has already passed. If a plan exists, propose changes with "
                + "update_daily_plan only where it no longer fits the calendar."
        case .planTomorrow:
            "Plan tomorrow. Call get_daily_plan for tomorrow. If there is no plan yet, propose one with create_daily_plan: plan "
                + "around my calendar entries and leave them as they are; put open tasks that are overdue or due by tomorrow (get_tasks with view "
                + "\"overdue\", \"today\" and \"upcoming\") and fitting suggestions from get_day_context into tomorrow's free time; "
                + "leave short breaks and stay within my active hours. If a plan exists, leave it as it is."
        case .draftReplies:
            "Draft replies. Call get_waiting_mail. For mail that has no draft yet (no draftId) and whose answer is clear from "
                + "the sender and the subject alone, write a short, friendly reply with draft_email and its replyTo, in the "
                + "language the sender most likely uses. You may offer two free times from get_day_context when someone asks "
                + "to meet. Never invent facts, dates or promises, and add a note when I need to check something. You cannot "
                + "read what a mail says, so leave out mail whose answer depends on it. Write at most \(draftsPerRun) drafts "
                + "in one run. You cannot send mail: I check the drafts and send them myself."
        case .rateFreeTime:
            "Rate my free time. Call get_free_time for this week and rate the activities nobody has rated yet with "
                + "rate_free_time, each with one short reason. Never change a rating I made myself. If daySplits shows free "
                + "time I have not logged yet, remind me in the summary; never log free time I did not tell you about."
        }
    }

    /// Whether the message last copied still matches the settings and the time zone.
    public func copiedMessageIsCurrent(timeZone: TimeZone) -> Bool {
        guard let copiedMessage else { return false }
        return copiedMessage == setupMessage(timeZone: timeZone)
    }

    // MARK: Coding

    private enum CodingKeys: String, CodingKey {
        case morningMinutes, eveningMinutes, morning, evening, copiedMessage, copiedAt
    }

    /// Missing values take the defaults and unknown steps are dropped, so older or newer
    /// saved settings still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ClaudeRoutine()
        func steps(_ key: CodingKeys, _ fallback: Set<Step>) -> Set<Step> {
            guard let raw = try? container.decodeIfPresent([String].self, forKey: key) else { return fallback }
            return Set(raw.compactMap(Step.init(rawValue:)))
        }
        self.init(morningMinutes: (try? container.decodeIfPresent(Int.self, forKey: .morningMinutes)) ?? defaults.morningMinutes,
                  eveningMinutes: (try? container.decodeIfPresent(Int.self, forKey: .eveningMinutes)) ?? defaults.eveningMinutes,
                  morning: steps(.morning, defaults.morning),
                  evening: steps(.evening, defaults.evening),
                  copiedMessage: try? container.decodeIfPresent(String.self, forKey: .copiedMessage),
                  copiedAt: try? container.decodeIfPresent(Date.self, forKey: .copiedAt))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(morningMinutes, forKey: .morningMinutes)
        try container.encode(eveningMinutes, forKey: .eveningMinutes)
        try container.encode(steps(in: .morning).map(\.rawValue), forKey: .morning)
        try container.encode(steps(in: .evening).map(\.rawValue), forKey: .evening)
        try container.encodeIfPresent(copiedMessage, forKey: .copiedMessage)
        try container.encodeIfPresent(copiedAt, forKey: .copiedAt)
    }
}
