import Foundation

/// Builds the mirror records described in docs/BRIDGE.md from domain snapshots.
/// The same records feed the backend mirror and the local read engine (`BridgeReader`),
/// so the server and the device answer identically.
public struct BridgePayloadBuilder: Sendable {
    public let calendar: Calendar

    /// `calendar` must carry the user's time zone; day keys and offsets are derived from it.
    public init(calendar: Calendar) {
        self.calendar = calendar
    }

    public var timeZone: TimeZone { calendar.timeZone }

    // MARK: Identifiers

    /// Mirror id of an Apple Calendar occurrence: `ek-` + 32 hex chars of
    /// SHA-256(eventIdentifier | occurrence start in UTC). Stable, short, not reversible.
    public static func externalEventID(eventIdentifier: String, occurrenceStart: Date) -> String {
        let utc = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        let digest = SHA256Digest.hex(eventIdentifier + "|" + ISODate.format(occurrenceStart, timeZone: utc))
        return "ek-" + digest.prefix(32)
    }

    public static func weekSummaryID(start: String) -> String { "week:\(start)" }
    public static func monthSummaryID(month: String) -> String { "month:\(month)" }

    // MARK: Records

    public func task(_ t: TaskSnapshot, updatedAt: Date) -> BridgeRecord {
        var p = Fields()
        p["title"] = .string(t.title)
        p["notes"] = t.notes.isEmpty ? nil : .string(t.notes)
        p["dueDate"] = date(t.dueDate)
        p["dueHasTime"] = .bool(t.dueHasTime)
        p["scheduledStart"] = date(t.scheduledStart)
        // Start of the task's time frame ("can be done from"), when it has one.
        p["startsOn"] = date(t.notBefore)
        p["priority"] = .string(t.priority.name)
        p["isCompleted"] = .bool(t.isCompleted)
        p["completedAt"] = date(t.completedAt)
        p["listName"] = t.listName.map(JSONValue.string)
        p["tags"] = strings(t.tags)
        p["estimatedMinutes"] = t.estimatedMinutes.map { .number(Double($0)) }
        p["createdAt"] = date(t.createdAt)
        p["recurrence"] = t.recurrence.map { .string($0.summary) }
        if t.subtaskCount > 0 {
            p["subtasks"] = ["total": .number(Double(t.subtaskCount)), "completed": .number(Double(t.completedSubtaskCount))]
        }
        return BridgeRecord(module: .tasks, kind: .task, id: t.id.uuidString, updatedAt: updatedAt, payload: p.value)
    }

    /// STANDARD events keep their UUID; Apple Calendar occurrences must already carry
    /// `externalEventID(…)` as their `AgendaEvent.id`.
    public func event(_ e: AgendaEvent, updatedAt: Date) -> BridgeRecord {
        var p = Fields()
        p["title"] = .string(e.title)
        p["start"] = date(e.start)
        p["end"] = date(e.end)
        p["isAllDay"] = .bool(e.isAllDay)
        p["location"] = nonEmpty(e.location)
        p["notes"] = nonEmpty(e.notes)
        p["source"] = .string(e.source == .apple ? "apple" : "standard")
        p["calendarName"] = nonEmpty(e.calendarName)
        p["isRecurring"] = .bool(e.isRecurring)
        let kind: EntityKind = e.source == .apple ? .externalEvent : .event
        return BridgeRecord(module: .calendar, kind: kind, id: e.id, updatedAt: updatedAt, payload: p.value)
    }

    public func dailyPlan(id: UUID, day: Date, blocks: [PlannedBlock], notes: String, updatedAt: Date) -> BridgeRecord {
        var p = Fields()
        p["date"] = .string(DayMath.dayKey(day, calendar: calendar))
        p["blocks"] = .array(blocks.sorted { $0.interval.start < $1.interval.start }.map { block in
            var b = Fields()
            b["id"] = .string(block.id.uuidString)
            b["title"] = .string(block.title)
            b["start"] = date(block.interval.start)
            b["end"] = date(block.interval.end)
            b["kind"] = .string(block.kind.rawValue)
            b["taskId"] = block.taskID.map { .string($0.uuidString) }
            return b.value
        })
        p["notes"] = notes.isEmpty ? nil : .string(notes)
        return BridgeRecord(module: .planner, kind: .dailyPlan, id: id.uuidString, updatedAt: updatedAt, payload: p.value)
    }

    public func habit(_ h: HabitSnapshot, category: String?, today: Date, updatedAt: Date) -> BridgeRecord {
        var p = Fields()
        p["name"] = .string(h.name)
        p["schedule"] = Self.schedule(h.schedule)
        p["scheduleSummary"] = .string(h.schedule.summary)
        p["routine"] = .string(h.routine.rawValue)
        p["category"] = nonEmpty(category)
        p["isArchived"] = .bool(h.isArchived)
        let streak = HabitStreakCalculator.streak(for: h, today: today, calendar: calendar)
        p["streak"] = .number(Double(streak.current))
        p["streakUnit"] = .string(streak.unit.rawValue)
        p["longestStreak"] = .number(Double(streak.longest))
        let todayKey = DayMath.dayKey(today, calendar: calendar)
        let cutoff = DayMath.dayKey(DayMath.addDays(-364, to: today, calendar: calendar), calendar: calendar)
        let keys = Set(h.completionDays.map { DayMath.dayKey($0, calendar: calendar) })
        p["isDoneToday"] = .bool(keys.contains(todayKey))
        p["completionDays"] = strings(keys.filter { $0 >= cutoff && $0 <= todayKey }.sorted())
        return BridgeRecord(module: .habits, kind: .habit, id: h.id.uuidString, updatedAt: updatedAt, payload: p.value)
    }

    public static func schedule(_ schedule: HabitSchedule) -> JSONValue {
        switch schedule {
        case .daily: return ["type": "daily"]
        case .weekdays(let days): return ["type": "weekdays", "weekdays": .array(days.sorted().map { .number(Double($0)) })]
        case .timesPerWeek(let n): return ["type": "timesPerWeek", "timesPerWeek": .number(Double(n))]
        }
    }

    public func journalEntry(_ j: JournalEntrySnapshot, updatedAt: Date) -> BridgeRecord {
        var p = Fields()
        p["day"] = .string(DayMath.dayKey(j.day, calendar: calendar))
        p["title"] = j.title.isEmpty ? nil : .string(j.title)
        p["body"] = .string(j.body)
        p["mood"] = j.mood.map { .number(Double($0.rawValue)) }
        p["gratitude"] = strings(j.gratitude)
        p["tags"] = strings(j.tags)
        return BridgeRecord(module: .journal, kind: .journalEntry, id: j.id.uuidString, updatedAt: updatedAt, payload: p.value)
    }

    public func collectionItem(_ item: CollectorItemSnapshot, model: String?, updatedAt: Date) -> BridgeRecord {
        var p = Fields()
        p["name"] = .string(item.name)
        p["brand"] = nonEmpty(item.brand)
        p["model"] = nonEmpty(model)
        p["category"] = .string(item.categoryName)
        p["purchaseDate"] = item.purchaseDate.map { .string(DayMath.dayKey($0, calendar: calendar)) }
        if let price = item.purchasePrice {
            p["purchasePrice"] = ["amount": .number(price.majorValue), "currency": .string(price.currencyCode)]
        }
        p["rating"] = item.rating.map { .number(Double($0)) }
        p["notes"] = nonEmpty(item.notes)
        p["isWishlist"] = .bool(item.isWishlist)
        p["isFavorite"] = .bool(item.isFavorite)
        p["tags"] = strings(item.tags)
        return BridgeRecord(module: .collector, kind: .collectionItem, id: item.id.uuidString, updatedAt: updatedAt, payload: p.value)
    }

    public func note(_ n: KnowledgeNoteSnapshot, source: String?) -> BridgeRecord {
        var p = Fields()
        p["title"] = .string(n.title)
        p["body"] = .string(n.body)
        p["kind"] = .string(n.kind.rawValue)
        p["tags"] = strings(n.tags)
        p["isFavorite"] = .bool(n.isFavorite)
        p["updatedAt"] = date(n.updatedAt)
        p["source"] = nonEmpty(source)
        return BridgeRecord(module: .knowledge, kind: .note, id: n.id.uuidString, updatedAt: n.updatedAt, payload: p.value)
    }

    public struct MilestoneInfo: Hashable, Sendable {
        public var id: UUID
        public var title: String
        public var isCompleted: Bool
        public init(id: UUID, title: String, isCompleted: Bool) {
            self.id = id
            self.title = title
            self.isCompleted = isCompleted
        }
    }

    public func goal(_ g: GoalSnapshot, details: String, milestones: [MilestoneInfo], now: Date, updatedAt: Date) -> BridgeRecord {
        var p = Fields()
        p["title"] = .string(g.title)
        p["details"] = details.isEmpty ? nil : .string(details)
        p["horizon"] = .string(g.horizon.rawValue)
        p["category"] = nonEmpty(g.category)
        p["deadline"] = g.deadline.map { .string(DayMath.dayKey($0, calendar: calendar)) }
        p["progress"] = .number((g.progress * 1000).rounded() / 1000)
        p["progressMode"] = .string(g.progressMode.rawValue)
        p["pace"] = .string(g.pace(now: now).rawValue)
        p["milestones"] = .array(milestones.map {
            ["id": .string($0.id.uuidString), "title": .string($0.title), "isCompleted": .bool($0.isCompleted)]
        })
        p["completedAt"] = date(g.completedAt)
        return BridgeRecord(module: .goals, kind: .goal, id: g.id.uuidString, updatedAt: updatedAt, payload: p.value)
    }

    public func focusSession(_ s: FocusSessionSnapshot, taskID: UUID? = nil) -> BridgeRecord {
        var p = Fields()
        p["startedAt"] = date(s.startedAt)
        p["endedAt"] = date(s.endedAt)
        p["taskId"] = taskID.map { .string($0.uuidString) }
        p["focusedSeconds"] = .number(s.focusedSeconds.rounded())
        p["label"] = nonEmpty(s.label)
        p["category"] = nonEmpty(s.category)
        p["wasCompleted"] = .bool(s.wasCompleted)
        return BridgeRecord(module: .focus, kind: .focusSession, id: s.id.uuidString, updatedAt: s.endedAt, payload: p.value)
    }

    public func customModule(id: UUID, _ d: CustomModuleDefinition, createdAt: Date, updatedAt: Date) -> BridgeRecord {
        var p = Fields()
        p["name"] = .string(d.name)
        p["symbol"] = .string(d.symbol)
        p["fields"] = .array(d.fields.map(Self.customField))
        if !d.removedFields.isEmpty { p["removedFields"] = .array(d.removedFields.map(Self.customField)) }
        p["primaryFieldId"] = d.primaryFieldID.map(JSONValue.string)
        p["aggregation"] = .string(d.aggregation.rawValue)
        p["chart"] = .string(d.chart.rawValue)
        p["showOnHome"] = .bool(d.showOnHome)
        p["dailyGoal"] = d.dailyGoal.map(JSONValue.number)
        p["createdAt"] = date(createdAt)
        return BridgeRecord(module: .custom, kind: .customModule, id: id.uuidString, updatedAt: updatedAt, payload: p.value)
    }

    public static func customField(_ f: CustomField) -> JSONValue {
        var p = Fields()
        p["id"] = .string(f.id)
        p["name"] = .string(f.name)
        p["type"] = .string(f.type.rawValue)
        p["unit"] = f.unit.map(JSONValue.string)
        if f.type == .choice { p["choices"] = .array(f.choices.map(JSONValue.string)) }
        p["required"] = .bool(f.isRequired)
        p["minimum"] = f.minimum.map(JSONValue.number)
        p["maximum"] = f.maximum.map(JSONValue.number)
        return p.value
    }

    public func customEntry(_ e: CustomEntrySnapshot) -> BridgeRecord {
        var p = Fields()
        p["moduleId"] = .string(e.moduleID.uuidString)
        p["date"] = date(e.date)
        p["day"] = .string(DayMath.dayKey(e.date, calendar: calendar))
        p["values"] = .object(e.values)
        p["note"] = nonEmpty(e.note)
        return BridgeRecord(module: .custom, kind: .customEntry, id: e.id.uuidString, updatedAt: e.updatedAt, payload: p.value)
    }

    /// The look and layout (kind `app_layout`, id `current`): the current choices, the presets
    /// `update_app_layout` accepts and the ten most recent changes, newest first.
    public func appLayout(_ layout: AppLayout, history: AppLayoutHistory, updatedAt: Date) -> BridgeRecord {
        var p = Fields()
        p["mode"] = .string(layout.mode.rawValue)
        p["accent"] = .string(layout.accent.rawValue)
        p["density"] = .string(layout.density.rawValue)
        p["homeSections"] = strings(layout.home.visibleSections.map(\.rawValue))
        p["hiddenHomeSections"] = strings(layout.home.order.filter { !layout.home.isVisible($0) }.map(\.rawValue))
        p["tabs"] = strings(layout.tabs.primary.map(\.rawValue))
        p["recentChanges"] = .array(history.revisions.reversed().prefix(10).map { revision in
            var c = Fields()
            c["date"] = date(revision.date)
            c["summary"] = .string(revision.summary)
            c["changes"] = strings(revision.changes)
            c["undone"] = .bool(revision.undoneAt != nil)
            return c.value
        })
        p["options"] = AppLayoutOptions.json
        return BridgeRecord(module: .appearance, kind: .appLayout, id: Self.appLayoutID, updatedAt: updatedAt, payload: p.value)
    }

    public static let appLayoutID = "current"

    /// One day of Apple Health aggregates. Only built when the user authorised health data for Claude.
    public func healthDay(_ h: HealthDaySummary, sleep: SleepNight?, updatedAt: Date) -> BridgeRecord {
        let key = DayMath.dayKey(h.day, calendar: calendar)
        var p = Fields()
        p["day"] = .string(key)
        if let sleep {
            var s = Fields()
            s["asleepSeconds"] = .number(sleep.asleep.rounded())
            s["inBedSeconds"] = .number(sleep.inBed.rounded())
            s["bedtime"] = date(sleep.bedtime)
            s["wakeTime"] = date(sleep.wakeTime)
            if sleep.hasStageData {
                var stages: [String: JSONValue] = [:]
                for (stage, seconds) in sleep.stages where seconds > 0 { stages[stage.rawValue] = .number(seconds.rounded()) }
                s["stages"] = .object(stages)
            }
            p["sleep"] = s.value
        }
        p["steps"] = h.steps.map { .number(Double($0)) }
        p["activeEnergyKcal"] = h.activeEnergyKilocalories.map { .number($0.rounded()) }
        p["exerciseMinutes"] = h.exerciseMinutes.map { .number(Double($0)) }
        p["distanceMeters"] = h.distanceMeters.map { .number($0.rounded()) }
        p["restingHeartRate"] = h.restingHeartRate.map { .number($0.rounded()) }
        p["workouts"] = .array(h.workouts.map { w in
            var o = Fields()
            o["activity"] = .string(w.activityName)
            o["start"] = date(w.start)
            o["durationMinutes"] = .number((w.duration / 60).rounded())
            o["energyKcal"] = w.activeEnergyKilocalories.map { .number($0.rounded()) }
            o["distanceMeters"] = w.distanceMeters.map { .number($0.rounded()) }
            return o.value
        })
        return BridgeRecord(module: .health, kind: .healthDay, id: key, updatedAt: updatedAt, payload: p.value)
    }

    public enum SummaryPeriod: String, Sendable { case week, month }

    /// A weekly or monthly summary. `includeHealth: false` strips sleep figures so health data
    /// never leaves the device through Insights unless health access was authorised.
    public func periodSummary(_ s: PeriodSummary, period: SummaryPeriod, includeHealth: Bool, updatedAt: Date) -> BridgeRecord {
        let startKey = DayMath.dayKey(s.period.start, calendar: calendar)
        var p = Fields()
        p["period"] = .string(period.rawValue)
        p["start"] = .string(startKey)
        p["endExclusive"] = .string(DayMath.dayKey(s.period.end, calendar: calendar))
        p["tasksCompleted"] = .number(Double(s.tasksCompleted))
        p["tasksCreated"] = .number(Double(s.tasksCreated))
        p["tasksOverdueAtEnd"] = .number(Double(s.tasksOverdueAtEnd))
        p["focusMinutes"] = .number(Double(s.focusMinutes))
        p["focusSessions"] = .number(Double(s.focusSessions))
        p["focusMinutesByCategory"] = .object(s.focusMinutesByCategory.mapValues { .number(Double($0)) })
        p["habitCompletionRate"] = metric(s.habitCompletionRate)
        if includeHealth { p["averageSleepHours"] = metric(s.averageSleepHours) }
        p["journalEntries"] = .number(Double(s.journalEntries))
        p["activeGoals"] = .number(Double(s.activeGoals))
        p["averageGoalProgress"] = metric(s.averageGoalProgress)
        p["tasksCompletedChange"] = s.tasksCompletedChange.map { .number(Double($0)) }
        p["focusMinutesChange"] = s.focusMinutesChange.map { .number(Double($0)) }
        p["days"] = .array(s.days.map { d in
            var o = Fields()
            o["day"] = .string(DayMath.dayKey(d.day, calendar: calendar))
            o["tasksCompleted"] = .number(Double(d.tasksCompleted))
            o["focusMinutes"] = .number(Double(d.focusMinutes))
            o["habitsDone"] = .number(Double(d.habitsDone))
            if includeHealth { o["sleepHours"] = d.sleepHours.map { .number(($0 * 10).rounded() / 10) } }
            return o.value
        })
        let id = period == .week ? Self.weekSummaryID(start: startKey) : Self.monthSummaryID(month: String(startKey.prefix(7)))
        return BridgeRecord(module: .insights, kind: .periodSummary, id: id, updatedAt: updatedAt, payload: p.value)
    }

    // MARK: Helpers

    func date(_ value: Date?) -> JSONValue? {
        value.map { .string(ISODate.format($0, timeZone: timeZone)) }
    }

    func strings(_ values: [String]) -> JSONValue { .array(values.map(JSONValue.string)) }

    func nonEmpty(_ value: String?) -> JSONValue? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return .string(value)
    }

    private func metric(_ m: Metric?) -> JSONValue? {
        m.map { ["value": .number(($0.value * 1000).rounded() / 1000), "provenance": .string($0.provenance.rawValue)] }
    }
}

/// An object builder that drops `nil` values (unknown values are omitted, never invented).
struct Fields {
    private(set) var storage: [String: JSONValue] = [:]

    subscript(key: String) -> JSONValue? {
        get { storage[key] }
        set { storage[key] = newValue }
    }

    var value: JSONValue { .object(storage) }
}
