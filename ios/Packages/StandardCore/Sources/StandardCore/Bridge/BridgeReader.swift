import Foundation

/// Answers Claude's read tools from mirror records (docs/BRIDGE.md).
/// Swift port of backend/src/mcp/reads.ts: the device answers read commands with it, and
/// the server gives Claude the same answers from the mirror. Nothing is estimated or invented.
public struct BridgeReader {
    public struct ReadError: Error, Equatable, Sendable {
        public var message: String
        public init(_ message: String) { self.message = message }
    }

    public let list: ([EntityKind]) -> [BridgeRecord]
    public let get: (EntityKind, String) -> BridgeRecord?
    public let calendar: Calendar
    public let now: Date

    /// `calendar` must carry the user's time zone; weeks start on Monday regardless of locale,
    /// matching the server.
    public init(calendar: Calendar, now: Date, list: @escaping ([EntityKind]) -> [BridgeRecord],
                get: ((EntityKind, String) -> BridgeRecord?)? = nil) {
        var calendar = calendar
        calendar.firstWeekday = 2
        self.calendar = calendar
        self.now = now
        self.list = list
        self.get = get ?? { kind, id in list([kind]).first { $0.id == id } }
    }

    /// Convenience over an in-memory record set.
    public init(calendar: Calendar, now: Date, records: [BridgeRecord]) {
        self.init(calendar: calendar, now: now, list: { kinds in records.filter { kinds.contains($0.kind) } })
    }

    public static let toolNames: Set<String> = [
        "get_calendar_events", "get_available_time", "get_tasks", "get_habits", "get_habit_history",
        "get_sleep_summary", "get_activity_summary", "search_journal", "get_journal_entry",
        "search_collection", "get_collection_item", "search_notes", "get_goals", "get_daily_plan",
        "get_focus_history", "get_weekly_summary", "get_monthly_summary", "get_custom_modules", "get_custom_entries",
        "get_app_layout", "get_day_context", "get_free_time", "get_waiting_mail",
    ]

    /// Kinds a read tool needs, so callers can build only those records.
    public static func kinds(for toolName: String) -> [EntityKind] {
        switch toolName {
        case "get_calendar_events", "get_available_time": [.event, .externalEvent]
        case "get_tasks": [.task]
        case "get_habits", "get_habit_history": [.habit]
        case "get_sleep_summary", "get_activity_summary": [.healthDay]
        case "search_journal", "get_journal_entry": [.journalEntry]
        case "search_collection", "get_collection_item": [.collectionItem]
        case "search_notes": [.note]
        case "get_goals": [.goal]
        case "get_daily_plan": [.dailyPlan]
        case "get_focus_history": [.focusSession]
        case "get_weekly_summary", "get_monthly_summary": [.periodSummary]
        case "get_custom_modules", "get_custom_entries": [.customModule, .customEntry]
        case "get_app_layout": [.appLayout]
        case "get_day_context": [.dayContext, .planningProfile]
        case "get_free_time": [.freeTimeEntry, .freeTimeProfile, .freeTimeDay]
        case "get_waiting_mail": [.mailMailbox, .mailWaiting, .mailDraft]
        default: []
        }
    }

    public func run(_ toolName: String, arguments: [String: JSONValue]) throws -> JSONValue {
        let a = Args(arguments)
        switch toolName {
        case "get_calendar_events": return try calendarEvents(a)
        case "get_available_time": return try availableTime(a)
        case "get_tasks": return tasks(a)
        case "get_habits": return habits(a)
        case "get_habit_history": return try habitHistory(a)
        case "get_sleep_summary": return sleepSummary(a)
        case "get_activity_summary": return activitySummary(a)
        case "search_journal": return try searchJournal(a)
        case "get_journal_entry": return try single(.journalEntry, a, "journal entry")
        case "search_collection": return searchCollection(a)
        case "get_collection_item": return try single(.collectionItem, a, "collection item")
        case "search_notes": return searchNotes(a)
        case "get_goals": return goals(a)
        case "get_daily_plan": return try dailyPlan(a)
        case "get_focus_history": return focusHistory(a)
        case "get_weekly_summary": return try weeklySummary(a)
        case "get_monthly_summary": return try monthlySummary(a)
        case "get_custom_modules": return customModules()
        case "get_custom_entries": return try customEntries(a)
        case "get_app_layout": return try appLayout()
        case "get_day_context": return try dayContext(a)
        case "get_free_time": return try freeTime(a)
        case "get_waiting_mail": return try waitingMail(a)
        default: throw ReadError("Unknown read tool \(toolName).")
        }
    }

    // MARK: Calendar

    private struct EventLike { var record: BridgeRecord; var start: Date; var end: Date; var allDay: Bool }

    private func events() -> [EventLike] {
        list([.event, .externalEvent]).compactMap { record in
            guard let start = time(record.payload["start"]), let end = time(record.payload["end"]) else { return nil }
            return EventLike(record: record, start: start, end: max(start, end), allDay: record.payload["isAllDay"]?.boolValue == true)
        }
    }

    private func calendarEvents(_ a: Args) throws -> JSONValue {
        guard let start = dateTime(a["start"]), let end = dateTime(a["end"]) else {
            throw ReadError("start and end must be ISO 8601 date-times with a time zone offset.")
        }
        guard end > start else { throw ReadError("end must be after start.") }
        guard end.timeIntervalSince(start) <= 92 * 86_400 else { throw ReadError("The range may span at most 92 days.") }
        let found = events()
            .filter { $0.start < end && ($0.end > start || ($0.end == $0.start && $0.start >= start)) }
            .sorted { $0.start < $1.start }
            .map { e -> JSONValue in
                var payload = e.record.payload.objectValue ?? [:]
                payload["source"] = .string(e.record.kind == .externalEvent ? "apple" : (payload["source"]?.stringValue ?? "standard"))
                return out(e.record, payload)
            }
        return ["timeZone": .string(calendar.timeZone.identifier), "count": int(found.count), "events": .array(found)]
    }

    private func availableTime(_ a: Args) throws -> JSONValue {
        let date = try requireDay(a["date"], "date")
        let dayStart = a["dayStart"] == nil ? 8 * 60 : a["dayStart"]?.stringValue.flatMap(DayMath.parseClockTime)
        let dayEnd = a["dayEnd"] == nil ? 20 * 60 : a["dayEnd"]?.stringValue.flatMap(DayMath.parseClockTime)
        guard let dayStart, let dayEnd, dayEnd > dayStart else {
            throw ReadError("dayStart and dayEnd must be HH:mm with dayStart before dayEnd.")
        }
        let minimum = max(5, Int((a["minimumMinutes"]?.doubleValue ?? 15).rounded(.down)))
        guard let windowStart = wallClock(date, dayStart), let windowEnd = wallClock(date, dayEnd) else {
            throw ReadError("date must be a date like 2026-03-01.")
        }
        let busy = events()
            .filter { !$0.allDay && $0.start < windowEnd && $0.end > windowStart }
            .map { (max($0.start, windowStart), min($0.end, windowEnd)) }
            .sorted { $0.0 < $1.0 }
        var merged: [(Date, Date)] = []
        for interval in busy {
            if let last = merged.last, interval.0 <= last.1 {
                merged[merged.count - 1].1 = max(last.1, interval.1)
            } else {
                merged.append(interval)
            }
        }
        var free: [JSONValue] = []
        var freeMinutes = 0
        var cursor = windowStart
        for (s, e) in merged + [(windowEnd, windowEnd)] {
            if s.timeIntervalSince(cursor) >= Double(minimum * 60) {
                let minutes = Int((s.timeIntervalSince(cursor) / 60).rounded())
                freeMinutes += minutes
                free.append(["start": iso(cursor), "end": iso(s), "minutes": int(minutes)])
            }
            cursor = max(cursor, e)
        }
        let busyMinutes = merged.reduce(0.0) { $0 + $1.1.timeIntervalSince($1.0) / 60 }
        return [
            "date": .string(date), "timeZone": .string(calendar.timeZone.identifier),
            "window": ["start": iso(windowStart), "end": iso(windowEnd)],
            "busyMinutes": int(Int(busyMinutes.rounded())),
            "freeMinutes": int(freeMinutes),
            "freeSlots": .array(free),
            "note": "Based on Life OS and Apple Calendar events the app has synced. All-day events are not counted as busy.",
        ]
    }

    // MARK: Tasks

    private static let priorityRank: [String: Int] = ["none": 0, "low": 1, "medium": 2, "high": 3]

    private func tasks(_ a: Args) -> JSONValue {
        let view = a["view"]?.stringValue ?? "today"
        let today = DayMath.dayInterval(containing: now, calendar: calendar)
        let listName = a["listName"]?.stringValue
        let query = a["query"]?.stringValue ?? ""

        var found = list([.task]).filter { record in
            let t = record.payload
            let completed = t["isCompleted"]?.boolValue == true
            let due = time(t["dueDate"]), scheduled = time(t["scheduledStart"]), completedAt = time(t["completedAt"])
            let overdue = !completed && due.map { t["dueHasTime"]?.boolValue == true ? $0 < now : $0 < today.start } == true
            let inView: Bool
            switch view {
            case "today":
                if completed {
                    inView = completedAt.map { $0 >= today.start && $0 < today.end } == true && (due == nil || due! < today.end)
                } else {
                    inView = due.map { $0 < today.end } == true || scheduled.map { $0 >= today.start && $0 < today.end } == true
                }
            case "upcoming":
                inView = !completed && (due.map { $0 >= today.end } == true || (due == nil && scheduled.map { $0 >= today.end } == true))
            case "scheduled": inView = !completed && scheduled != nil
            case "overdue": inView = overdue
            case "completed": inView = completed
            default: inView = true
            }
            guard inView else { return false }
            if let listName, TextSearch.normalize(t["listName"]?.stringValue ?? "") != TextSearch.normalize(listName) { return false }
            return TextSearch.matches(query, fields: [t["title"]?.stringValue, t["notes"]?.stringValue] + strings(t["tags"]))
        }
        found.sort { a, b in
            let pa = a.payload, pb = b.payload
            if view == "completed" { return (time(pb["completedAt"]) ?? .distantPast) < (time(pa["completedAt"]) ?? .distantPast) }
            let ca = pa["isCompleted"]?.boolValue == true, cb = pb["isCompleted"]?.boolValue == true
            if ca != cb { return !ca }
            let da = time(pa["dueDate"]) ?? .distantFuture, db = time(pb["dueDate"]) ?? .distantFuture
            if da != db { return da < db }
            let ra = Self.priorityRank[pa["priority"]?.stringValue ?? "none"] ?? 0
            let rb = Self.priorityRank[pb["priority"]?.stringValue ?? "none"] ?? 0
            if ra != rb { return ra > rb }
            return (pa["title"]?.stringValue ?? "").localizedStandardCompare(pb["title"]?.stringValue ?? "") == .orderedAscending
        }
        let limit = limitOf(a, 50)
        return [
            "view": .string(view), "timeZone": .string(calendar.timeZone.identifier), "total": int(found.count),
            "tasks": .array(found.prefix(limit).map { out($0) }),
        ]
    }

    // MARK: Habits

    private func habits(_ a: Args) -> JSONValue {
        let includeArchived = a["includeArchived"]?.boolValue == true
        let found = list([.habit])
            .filter { includeArchived || $0.payload["isArchived"]?.boolValue != true }
            .sorted { name($0, "name") < name($1, "name") }
            .map { record -> JSONValue in
                var payload = record.payload.objectValue ?? [:]
                payload.removeValue(forKey: "completionDays")
                return out(record, payload)
            }
        return ["count": int(found.count), "habits": .array(found)]
    }

    private func habitHistory(_ a: Args) throws -> JSONValue {
        let id = a["habitId"]?.stringValue ?? ""
        guard let habit = get(.habit, id) else { throw ReadError("No habit with id \(id).") }
        let days = daysOf(a, 30, max: 365)
        let today = DayMath.dayKey(now, calendar: calendar)
        let from = DayMath.dayKey(DayMath.addDays(-(days - 1), to: now, calendar: calendar), calendar: calendar)
        let done = Set(strings(habit.payload["completionDays"]).filter { $0 >= from && $0 <= today }).sorted()
        var summary: [String: JSONValue] = ["id": .string(habit.id)]
        summary["name"] = habit.payload["name"]
        summary["schedule"] = habit.payload["schedule"]
        return [
            "habit": .object(summary), "from": .string(from), "to": .string(today),
            "completedDays": .array(done.map(JSONValue.string)), "completedCount": int(done.count),
            "note": "Days on which the habit was recorded as done. Whether a day was scheduled depends on the habit schedule.",
        ]
    }

    // MARK: Health

    private func healthDays(_ days: Int) -> [(day: String, payload: JSONValue)] {
        let today = DayMath.dayKey(now, calendar: calendar)
        let from = DayMath.dayKey(DayMath.addDays(-(days - 1), to: now, calendar: calendar), calendar: calendar)
        return list([.healthDay])
            .map { (day: $0.payload["day"]?.stringValue ?? $0.id, payload: $0.payload) }
            .filter { $0.day >= from && $0.day <= today }
            .sorted { $0.day < $1.day }
    }

    private func sleepSummary(_ a: Args) -> JSONValue {
        let days = daysOf(a, 7)
        let nights: [[String: JSONValue]] = healthDays(days).compactMap { d in
            guard var sleep = d.payload["sleep"]?.objectValue, sleep["asleepSeconds"]?.doubleValue != nil else { return nil }
            sleep["day"] = .string(d.day)
            return sleep
        }
        let hours = nights.map { ($0["asleepSeconds"]?.doubleValue ?? 0) / 3600 }
        return [
            "days": int(days), "nightsWithData": int(nights.count),
            "averageAsleepHours": rounded(average(hours), 1),
            "nights": .array(nights.map(JSONValue.object)),
            "note": .string(nights.isEmpty
                ? "No sleep data was recorded in Apple Health for this period."
                : "Recorded by Apple Health. This is not medical advice."),
        ]
    }

    private func activitySummary(_ a: Args) -> JSONValue {
        let days = daysOf(a, 7)
        let entries = healthDays(days).map { d -> [String: JSONValue] in
            [
                "day": .string(d.day),
                "steps": d.payload["steps"]?.doubleValue.map(JSONValue.number) ?? .null,
                "activeEnergyKcal": d.payload["activeEnergyKcal"]?.doubleValue.map(JSONValue.number) ?? .null,
                "exerciseMinutes": d.payload["exerciseMinutes"]?.doubleValue.map(JSONValue.number) ?? .null,
                "standHours": d.payload["standHours"]?.doubleValue.map(JSONValue.number) ?? .null,
                "workouts": d.payload["workouts"]?.arrayValue.map(JSONValue.array) ?? .array([]),
            ]
        }
        func pick(_ key: String) -> [Double] { entries.compactMap { $0[key]?.doubleValue } }
        let withData = entries.filter { e in ["steps", "activeEnergyKcal", "exerciseMinutes"].contains { e[$0]?.doubleValue != nil } }
        return [
            "days": int(days), "daysWithData": int(withData.count),
            "averages": [
                "steps": rounded(average(pick("steps")), 0),
                "activeEnergyKcal": rounded(average(pick("activeEnergyKcal")), 0),
                "exerciseMinutes": rounded(average(pick("exerciseMinutes")), 0),
            ],
            "entries": .array(entries.map(JSONValue.object)),
            "note": "Recorded by Apple Health; days without data are omitted from averages. This is not medical advice.",
        ]
    }

    // MARK: Journal

    private func searchJournal(_ a: Args) throws -> JSONValue {
        let query = a["query"]?.stringValue
        let tag = a["tag"]?.stringValue
        let from = try a["from"] == nil ? nil : requireDay(a["from"], "from")
        let to = try a["to"] == nil ? nil : requireDay(a["to"], "to")
        let entries = list([.journalEntry])
            .filter { r in
                let p = r.payload, day = p["day"]?.stringValue ?? ""
                if let from, day < from { return false }
                if let to, day > to { return false }
                if let tag, !strings(p["tags"]).contains(where: { TextSearch.normalize($0) == TextSearch.normalize(tag) }) { return false }
                return TextSearch.matches(query ?? "", fields: [p["title"]?.stringValue, p["body"]?.stringValue] + strings(p["tags"]) + strings(p["gratitude"]))
            }
            .sorted { ($0.payload["day"]?.stringValue ?? "") > ($1.payload["day"]?.stringValue ?? "") }
        let limit = limitOf(a, 20, max: 100)
        return [
            "total": int(entries.count),
            "entries": .array(entries.prefix(limit).map { r -> JSONValue in
                [
                    "id": .string(r.id), "day": r.payload["day"] ?? .null, "title": r.payload["title"] ?? .null,
                    "mood": r.payload["mood"] ?? .null, "tags": .array(strings(r.payload["tags"]).map(JSONValue.string)),
                    "excerpt": .string(TextSearch.excerpt(of: r.payload["body"]?.stringValue ?? "", around: query, radius: 120)),
                ]
            }),
            "note": "Use get_journal_entry for the full text of one entry.",
        ]
    }

    private func single(_ kind: EntityKind, _ a: Args, _ label: String) throws -> JSONValue {
        let id = a["id"]?.stringValue ?? ""
        guard let record = get(kind, id) else { throw ReadError("No \(label) with id \(id).") }
        return out(record)
    }

    // MARK: Collector

    private func searchCollection(_ a: Args) -> JSONValue {
        let query = a["query"]?.stringValue ?? ""
        let category = a["category"]?.stringValue
        let wishlist = a["wishlist"]?.boolValue
        let favoritesOnly = a["favoritesOnly"]?.boolValue == true
        let items = list([.collectionItem])
            .filter { r in
                let p = r.payload
                if let category, TextSearch.normalize(p["category"]?.stringValue ?? "") != TextSearch.normalize(category) { return false }
                if let wishlist, (p["isWishlist"]?.boolValue == true) != wishlist { return false }
                if favoritesOnly && p["isFavorite"]?.boolValue != true { return false }
                return TextSearch.matches(query, fields: [p["name"]?.stringValue, p["brand"]?.stringValue, p["model"]?.stringValue,
                                                          p["category"]?.stringValue, p["notes"]?.stringValue] + strings(p["tags"]))
            }
            .sorted { name($0, "name") < name($1, "name") }
        let limit = limitOf(a, 50)
        return [
            "total": int(items.count),
            "items": .array(items.prefix(limit).map { out($0) }),
            "note": "Prices are the purchase prices the user recorded, not market values.",
        ]
    }

    // MARK: Knowledge

    private func searchNotes(_ a: Args) -> JSONValue {
        let query = a["query"]?.stringValue
        let kind = a["kind"]?.stringValue
        let tag = a["tag"]?.stringValue
        let notes = list([.note])
            .filter { r in
                let p = r.payload
                if let kind, p["kind"]?.stringValue != kind { return false }
                if let tag, !strings(p["tags"]).contains(where: { TextSearch.normalize($0) == TextSearch.normalize(tag) }) { return false }
                return TextSearch.matches(query ?? "", fields: [p["title"]?.stringValue, p["body"]?.stringValue, p["source"]?.stringValue] + strings(p["tags"]))
            }
            .sorted { (time($0.payload["updatedAt"]) ?? $0.updatedAt) > (time($1.payload["updatedAt"]) ?? $1.updatedAt) }
        let limit = limitOf(a, 50)
        return [
            "total": int(notes.count),
            "notes": .array(notes.prefix(limit).map { r -> JSONValue in
                var payload = r.payload.objectValue ?? [:]
                let body = payload.removeValue(forKey: "body")?.stringValue ?? ""
                payload["excerpt"] = .string(TextSearch.excerpt(of: body, around: query, radius: 160))
                return out(r, payload)
            }),
        ]
    }

    // MARK: Goals, planner, focus

    private func goals(_ a: Args) -> JSONValue {
        let includeCompleted = a["includeCompleted"]?.boolValue == true
        let found = list([.goal])
            .filter { includeCompleted || $0.payload["completedAt"] == nil || $0.payload["completedAt"]?.isNull == true }
            .sorted { (time($0.payload["deadline"]) ?? .distantFuture) < (time($1.payload["deadline"]) ?? .distantFuture) }
            .map { out($0) }
        return ["count": int(found.count), "goals": .array(found)]
    }

    private func dailyPlan(_ a: Args) throws -> JSONValue {
        let date = try requireDay(a["date"], "date")
        guard let plan = list([.dailyPlan]).first(where: { $0.payload["date"]?.stringValue == date }) else {
            return ["date": .string(date), "plan": .null, "note": "No plan has been created for this day."]
        }
        return ["date": .string(date), "plan": out(plan)]
    }

    private func focusHistory(_ a: Args) -> JSONValue {
        let days = daysOf(a, 7)
        let from = DayMath.startOfDay(DayMath.addDays(-(days - 1), to: now, calendar: calendar), calendar: calendar)
        let sessions = list([.focusSession])
            .filter { (time($0.payload["startedAt"]) ?? .distantPast) >= from }
            .sorted { (time($0.payload["startedAt"]) ?? .distantPast) > (time($1.payload["startedAt"]) ?? .distantPast) }
        var byCategory: [String: Int] = [:]
        var totalSeconds = 0.0
        for s in sessions {
            let seconds = s.payload["focusedSeconds"]?.doubleValue ?? 0
            totalSeconds += seconds
            byCategory[s.payload["category"]?.stringValue ?? "Uncategorised", default: 0] += Int((seconds / 60).rounded())
        }
        return [
            "days": int(days), "sessionCount": int(sessions.count),
            "totalFocusMinutes": int(Int((totalSeconds / 60).rounded())),
            "minutesByCategory": .object(byCategory.mapValues { .number(Double($0)) }),
            "sessions": .array(sessions.prefix(100).map { out($0) }),
        ]
    }

    // MARK: Insights

    private func weeklySummary(_ a: Args) throws -> JSONValue {
        let referenceKey = try a["weekOf"] == nil ? DayMath.dayKey(now, calendar: calendar) : requireDay(a["weekOf"], "weekOf")
        guard let reference = DayMath.parseDayKey(referenceKey, calendar: calendar) else { throw ReadError("weekOf must be a date like 2026-03-01.") }
        let weekday = calendar.component(.weekday, from: reference)
        let monday = DayMath.addDays(-((weekday + 5) % 7), to: reference, calendar: calendar)
        return periodSummary("week", start: DayMath.dayKey(monday, calendar: calendar))
    }

    private func monthlySummary(_ a: Args) throws -> JSONValue {
        let month = a["month"]?.stringValue ?? String(DayMath.dayKey(now, calendar: calendar).prefix(7))
        let parts = month.split(separator: "-")
        guard month.count == 7, parts.count == 2, parts[0].count == 4, Int(parts[0]) != nil,
              let m = Int(parts[1]), (1...12).contains(m) else {
            throw ReadError("month must look like 2026-03.")
        }
        return periodSummary("month", start: "\(month)-01")
    }

    private func periodSummary(_ period: String, start: String) -> JSONValue {
        guard let summary = list([.periodSummary]).first(where: {
            $0.payload["period"]?.stringValue == period && $0.payload["start"]?.stringValue == start
        }) else {
            return [
                "period": .string(period), "start": .string(start), "summary": .null,
                "note": "Life OS has not synced a summary for this period. The app shares the current and recent weeks and months only.",
            ]
        }
        return ["period": .string(period), "start": .string(start), "summary": out(summary)]
    }

    // MARK: Custom modules

    private func customModules() -> JSONValue {
        let entries = list([.customEntry])
        let today = DayMath.dayKey(now, calendar: calendar)
        let modules = list([.customModule])
            .sorted { a, b in
                let ta = time(a.payload["createdAt"]) ?? .distantPast, tb = time(b.payload["createdAt"]) ?? .distantPast
                return ta != tb ? ta < tb : a.id < b.id
            }
            .map { record -> JSONValue in
                var payload = record.payload.objectValue ?? [:]
                let mine = chronological(entries.filter { $0.payload["moduleId"]?.stringValue == record.id })
                payload["entryCount"] = int(mine.count)
                payload["lastEntryAt"] = mine.last?.payload["date"] ?? .null
                let todays = mine.filter { $0.payload["day"]?.stringValue == today }
                payload["today"] = todays.isEmpty ? .null : customDayValue(record.payload, todays)
                return out(record, payload)
            }
        return ["count": int(modules.count), "today": .string(today), "modules": .array(modules)]
    }

    private func customEntries(_ a: Args) throws -> JSONValue {
        let id = a["moduleId"]?.stringValue ?? ""
        guard let module = get(.customModule, id) else { throw ReadError("No custom module with id \(id).") }
        let days = daysOf(a, 30, max: 365)
        let limit = limitOf(a, 100, max: 500)
        let today = DayMath.dayKey(now, calendar: calendar)
        let from = DayMath.dayKey(DayMath.addDays(-(days - 1), to: now, calendar: calendar), calendar: calendar)
        let inRange = chronological(list([.customEntry]).filter {
            guard $0.payload["moduleId"]?.stringValue == id, let day = $0.payload["day"]?.stringValue else { return false }
            return day >= from && day <= today
        })
        let byDay = Dictionary(grouping: inRange) { $0.payload["day"]?.stringValue ?? "" }
        let daily: [JSONValue] = byDay.keys.sorted().map { day in
            let records = byDay[day]!
            return ["day": .string(day), "value": customDayValue(module.payload, records), "entries": int(records.count)]
        }
        var summary: [String: JSONValue] = ["id": .string(module.id)]
        for key in ["name", "fields", "primaryFieldId", "aggregation", "dailyGoal"] { summary[key] = module.payload[key] }
        return [
            "module": .object(summary), "from": .string(from), "to": .string(today), "count": int(inRange.count),
            "entries": .array(inRange.reversed().prefix(limit).map { out($0) }), "daily": .array(daily),
        ]
    }

    /// Oldest first; ties by id. Same order as the server.
    private func chronological(_ records: [BridgeRecord]) -> [BridgeRecord] {
        records.sorted { a, b in
            let ta = time(a.payload["date"]) ?? .distantPast, tb = time(b.payload["date"]) ?? .distantPast
            return ta != tb ? ta < tb : a.id < b.id
        }
    }

    /// A day's value from the module payload (same rules as `CustomModuleStats.dayValue`).
    private func customDayValue(_ module: JSONValue, _ entries: [BridgeRecord]) -> JSONValue {
        let primaryID = module["primaryFieldId"]?.stringValue
        let measurable: Set<String> = ["number", "rating", "toggle"]
        let fields = module["fields"]?.arrayValue ?? []
        guard let primaryID, fields.contains(where: { $0["id"]?.stringValue == primaryID && measurable.contains($0["type"]?.stringValue ?? "") }) else {
            return int(entries.count)
        }
        let numbers: [Double] = entries.compactMap { record in
            guard let value = record.payload["values"]?[primaryID] else { return nil }
            if let flag = value.boolValue { return flag ? 1 : 0 }
            return value.doubleValue
        }
        guard !numbers.isEmpty else { return .null }
        let sum = numbers.reduce(0, +)
        switch module["aggregation"]?.stringValue {
        case "average": return .number(CustomModuleStats.round2(sum / Double(numbers.count)))
        case "latest": return .number(CustomModuleStats.round2(numbers.last!))
        case "count": return int(numbers.count)
        default: return .number(CustomModuleStats.round2(sum))
        }
    }

    // MARK: Look and layout

    private func appLayout() throws -> JSONValue {
        guard let record = get(.appLayout, BridgePayloadBuilder.appLayoutID) else {
            throw ReadError("Life OS has not shared its look and layout yet. Ask the user to open the app once.")
        }
        return record.payload
    }

    // MARK: Day planning

    /// The days the app shared (today and the next 13), with what is on, free time and
    /// suggestions, and the user's planning preferences.
    private func dayContext(_ a: Args) throws -> JSONValue {
        let records = list([.dayContext])
        guard !records.isEmpty else {
            throw ReadError("Life OS has not shared its day planning yet. Ask the user to open the app once.")
        }
        let from = a["date"] == nil ? DayMath.dayKey(now, calendar: calendar) : try requireDay(a["date"], "date")
        let count = daysOf(a, 1, max: 14)
        guard let start = DayMath.parseDayKey(from, calendar: calendar) else { throw ReadError("date must be a date like 2026-03-01.") }
        let to = DayMath.dayKey(DayMath.addDays(count - 1, to: start, calendar: calendar), calendar: calendar)
        let days = records.filter { $0.id >= from && $0.id <= to }.sorted { $0.id < $1.id }.map { out($0) }
        var result: [String: JSONValue] = [
            "timeZone": .string(calendar.timeZone.identifier), "from": .string(from), "to": .string(to), "days": .array(days),
            "profile": get(.planningProfile, BridgePayloadBuilder.planningProfileID)?.payload ?? .null,
        ]
        if days.count < count {
            result["note"] = "Life OS shares its day planning for today and the next 13 days and refreshes it when the app opens."
        }
        return .object(result)
    }

    // MARK: Free time

    /// A week of free time (Monday to Sunday) by rating, day and activity, and the week before.
    /// Same rules as `FreeTimeWeek`, worked out on the records so ids stay as shared.
    private func freeTime(_ a: Args) throws -> JSONValue {
        guard let profile = get(.freeTimeProfile, BridgePayloadBuilder.freeTimeProfileID) else {
            throw ReadError("Life OS has not shared free time yet. Ask the user to allow Free time in Settings → Claude and open the app once.")
        }
        let referenceKey = a["weekOf"] == nil ? DayMath.dayKey(now, calendar: calendar) : try requireDay(a["weekOf"], "weekOf")
        guard let reference = DayMath.parseDayKey(referenceKey, calendar: calendar) else { throw ReadError("weekOf must be a date like 2026-03-01.") }
        let monday = FreeTimeWeek.monday(of: reference, calendar: calendar)
        let start = DayMath.dayKey(monday, calendar: calendar)
        let end = DayMath.dayKey(DayMath.addDays(6, to: monday, calendar: calendar), calendar: calendar)
        let previousStart = DayMath.dayKey(DayMath.addDays(-7, to: monday, calendar: calendar), calendar: calendar)

        struct Rated { var rating: String; var ratedBy: String?; var reason: String? }
        var ratings: [String: Rated] = [:]
        for item in profile.payload["ratings"]?.arrayValue ?? [] {
            guard let activity = item["activity"]?.stringValue, let rating = item["rating"]?.stringValue,
                  FreeTimeRating(rawValue: rating) != nil else { continue }
            let key = FreeTimeLog.key(activity)
            if ratings[key] == nil {
                ratings[key] = Rated(rating: rating, ratedBy: item["ratedBy"]?.stringValue, reason: item["reason"]?.stringValue)
            }
        }

        struct Entry { var record: BridgeRecord; var date: String; var activity: String; var minutes: Int; var created: Date; var key: String }
        let entries = list([.freeTimeEntry]).compactMap { record -> Entry? in
            guard let date = record.payload["date"]?.stringValue, date.count == 10, DayMath.parseDayKey(date, calendar: calendar) != nil,
                  let activity = record.payload["activity"]?.stringValue, !FreeTimeLog.key(activity).isEmpty,
                  let minutes = record.payload["minutes"]?.doubleValue, minutes >= 1 else { return nil }
            return Entry(record: record, date: date, activity: activity, minutes: Int(minutes.rounded()),
                         created: time(record.payload["createdAt"]) ?? Date(timeIntervalSince1970: 0), key: FreeTimeLog.key(activity))
        }.sorted { x, y in
            if x.date != y.date { return x.date < y.date }
            if x.created != y.created { return x.created < y.created }
            return x.record.id < y.record.id
        }

        func byRating(_ items: [Entry]) -> (total: Int, minutes: JSONValue) {
            var totals = ["productive": 0, "neutral": 0, "unproductive": 0, "unrated": 0]
            for item in items { totals[ratings[item.key]?.rating ?? "unrated", default: 0] += item.minutes }
            return (totals.values.reduce(0, +), .object(totals.mapValues { int($0) }))
        }

        let week = entries.filter { $0.date >= start && $0.date <= end }
        let previous = entries.filter { $0.date >= previousStart && $0.date < start }
        let weekTotals = byRating(week), previousTotals = byRating(previous)

        var dayKeys: [String] = []
        var byDay: [String: [Entry]] = [:]
        for item in week {
            if byDay[item.date] == nil { dayKeys.append(item.date) }
            byDay[item.date, default: []].append(item)
        }
        let days: [JSONValue] = dayKeys.map { key in
            let items = byDay[key] ?? []
            return [
                "date": .string(key), "totalMinutes": int(items.reduce(0) { $0 + $1.minutes }),
                "entries": .array(items.map { item in
                    ["id": .string(item.record.id), "activity": .string(item.activity), "minutes": int(item.minutes),
                     "rating": ratings[item.key].map { JSONValue.string($0.rating) } ?? .null]
                }),
            ]
        }

        struct Activity { var key: String; var title: String; var minutes: Int; var days: Set<String> }
        var activities: [String: Activity] = [:]
        for item in week {
            var activity = activities[item.key] ?? Activity(key: item.key, title: item.activity, minutes: 0, days: [])
            activity.title = item.activity
            activity.minutes += item.minutes
            activity.days.insert(item.date)
            activities[item.key] = activity
        }
        let ordered = activities.values.sorted { $0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.key < $1.key }
        let activityList: [JSONValue] = ordered.map { activity in
            var o: [String: JSONValue] = [
                "activity": .string(activity.title), "minutes": int(activity.minutes), "days": int(activity.days.count),
                "rating": .null,
            ]
            if let rated = ratings[activity.key] {
                o["rating"] = .string(rated.rating)
                if let ratedBy = rated.ratedBy { o["ratedBy"] = .string(ratedBy) }
                if let reason = rated.reason { o["reason"] = .string(reason) }
            }
            return .object(o)
        }

        // Each day's split as Life OS worked it out (the last week), with what is logged of it.
        func minutes(_ value: JSONValue?) -> Int? {
            guard let number = value?.doubleValue, number.isFinite, number >= 0 else { return nil }
            return Int(number.rounded())
        }
        let splits: [JSONValue] = list([.freeTimeDay]).compactMap { record -> (String, JSONValue)? in
            guard let date = record.payload["date"]?.stringValue, date.count == 10, DayMath.parseDayKey(date, calendar: calendar) != nil,
                  date >= start, date <= end,
                  let active = minutes(record.payload["activeMinutes"]), let busy = minutes(record.payload["calendarMinutes"]),
                  let focused = minutes(record.payload["focusMinutes"]), let free = minutes(record.payload["freeMinutes"]) else { return nil }
            let logged = (byDay[date] ?? []).reduce(0) { $0 + $1.minutes }
            var o: [String: JSONValue] = [
                "date": .string(date), "activeMinutes": int(active), "calendarMinutes": int(busy), "focusMinutes": int(focused),
                "freeMinutes": int(free), "loggedMinutes": int(logged), "unloggedMinutes": int(max(0, free - logged)),
            ]
            if let focus = record.payload["focus"]?.arrayValue {
                o["focus"] = .array(focus.compactMap { item -> JSONValue? in
                    guard let label = item["label"]?.stringValue, !label.isEmpty, let value = minutes(item["minutes"]) else { return nil }
                    return ["label": .string(label), "minutes": int(value)]
                })
            }
            return (date, .object(o))
        }.sorted { $0.0 < $1.0 }.map(\.1)

        var result: [String: JSONValue] = [
            "timeZone": .string(calendar.timeZone.identifier), "weekStart": .string(start), "weekEnd": .string(end),
            "totalMinutes": int(weekTotals.total), "minutesByRating": weekTotals.minutes, "days": .array(days),
            "daySplits": .array(splits),
            "activities": .array(activityList),
            "unratedActivities": .array(ordered.filter { ratings[$0.key] == nil }.map { .string($0.title) }),
            "previousWeek": ["weekStart": .string(previousStart), "totalMinutes": int(previousTotals.total),
                             "minutesByRating": previousTotals.minutes],
        ]
        if week.isEmpty {
            result["note"] = "No free time was logged this week. The user logs it in the evening reflection or under Free time; Life OS shares the last 12 weeks."
        }
        return .object(result)
    }

    // MARK: Mail

    /// The mailboxes, the mail that waits for a reply (newest first) and Claude's drafts.
    private func waitingMail(_ a: Args) throws -> JSONValue {
        func address(_ record: BridgeRecord) -> String { record.payload["address"]?.stringValue?.lowercased() ?? "" }
        func newestFirst(_ key: String) -> (BridgeRecord, BridgeRecord) -> Bool {
            { x, y in
                let tx = time(x.payload[key]) ?? Date(timeIntervalSince1970: 0), ty = time(y.payload[key]) ?? Date(timeIntervalSince1970: 0)
                return tx != ty ? tx > ty : x.id < y.id
            }
        }
        let mailboxes = list([.mailMailbox]).filter { $0.payload["address"]?.stringValue != nil }
            .sorted { address($0) != address($1) ? address($0) < address($1) : $0.id < $1.id }
        guard !mailboxes.isEmpty else {
            throw ReadError("Life OS has not shared a mailbox. Ask the user to add one under Settings → Mail, to allow Mail in Settings → Claude and to open the app once.")
        }
        let drafts = list([.mailDraft]).sorted(by: newestFirst("updatedAt"))
        let waiting = list([.mailWaiting]).sorted(by: newestFirst("receivedAt"))
        let limit = limitOf(a, 25, max: 100)
        var result: [String: JSONValue] = [
            "mailboxes": .array(mailboxes.map { out($0) }),
            "total": int(waiting.count),
            "messages": .array(waiting.prefix(limit).map { message in
                var payload = message.payload.objectValue ?? [:]
                if let draft = drafts.first(where: { $0.payload["replyTo"]?.stringValue == message.id }) {
                    payload["draftId"] = .string(draft.id)
                }
                return out(message, payload)
            }),
            "drafts": .array(drafts.map { out($0) }),
        ]
        if waiting.isEmpty {
            result["note"] = "No mail waits for a reply. Life OS leaves out spam, newsletters, advertising and mail the user set aside."
        }
        return .object(result)
    }

    // MARK: Helpers

    private struct Args {
        let values: [String: JSONValue]
        init(_ values: [String: JSONValue]) { self.values = values }
        /// Absent and explicit null are treated alike.
        subscript(key: String) -> JSONValue? {
            guard let value = values[key], !value.isNull else { return nil }
            return value
        }
    }

    private func out(_ record: BridgeRecord, _ payload: [String: JSONValue]? = nil) -> JSONValue {
        var result = payload ?? record.payload.objectValue ?? [:]
        result["id"] = .string(record.id)
        return .object(result)
    }

    private func time(_ value: JSONValue?) -> Date? {
        guard let text = value?.stringValue else { return nil }
        return ISODate.parse(text, calendar: calendar)
    }

    /// Full date-time with an explicit offset (`Z` or `±hh:mm`), as the server requires.
    private func dateTime(_ value: JSONValue?) -> Date? {
        guard let text = value?.stringValue, text.count > 10, text.contains("T") else { return nil }
        let zone = text.suffix(6)
        guard text.hasSuffix("Z") || ((zone.first == "+" || zone.first == "-") && zone.dropFirst(3).first == ":") else { return nil }
        return ISODate.parse(text, calendar: calendar)
    }

    private func requireDay(_ value: JSONValue?, _ name: String) throws -> String {
        guard let text = value?.stringValue, text.count == 10, DayMath.parseDayKey(text, calendar: calendar) != nil else {
            throw ReadError("\(name) must be a date like 2026-03-01.")
        }
        return text
    }

    private func wallClock(_ dayKey: String, _ minutes: Int) -> Date? {
        let parts = dayKey.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        components.hour = minutes / 60
        components.minute = minutes % 60
        return calendar.date(from: components)
    }

    private func iso(_ date: Date) -> JSONValue { .string(ISODate.format(date, timeZone: calendar.timeZone)) }
    private func int(_ value: Int) -> JSONValue { .number(Double(value)) }

    private func strings(_ value: JSONValue?) -> [String] { value?.arrayValue?.compactMap(\.stringValue) ?? [] }

    private func name(_ record: BridgeRecord, _ key: String) -> String {
        TextSearch.normalize(record.payload[key]?.stringValue ?? "")
    }

    private func limitOf(_ a: Args, _ fallback: Int, max upper: Int = 200) -> Int {
        guard let value = a["limit"]?.doubleValue, value != 0 else { return fallback }
        return min(max(1, Int(value.rounded(.down))), upper)
    }

    private func daysOf(_ a: Args, _ fallback: Int, max upper: Int = 90) -> Int {
        guard let value = a["days"]?.doubleValue, value != 0 else { return fallback }
        return min(max(1, Int(value.rounded(.down))), upper)
    }

    private func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    private func rounded(_ value: Double?, _ digits: Int) -> JSONValue {
        guard let value else { return .null }
        let factor = pow(10, Double(digits))
        return .number((value * factor).rounded() / factor)
    }
}
