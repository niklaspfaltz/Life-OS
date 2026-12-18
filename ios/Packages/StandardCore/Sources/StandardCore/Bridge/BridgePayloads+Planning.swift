import Foundation

/// Mirror records of the day planner (docs/BRIDGE.md): one `day_context` per day and the
/// `planning_profile`. Claude reads both with `get_day_context`.
public extension BridgePayloadBuilder {
    static let planningProfileID = "current"
    /// Today and the next 13 days.
    static let dayContextDays = 14
    /// Days that carry STANDARD's own suggestions (today and tomorrow).
    static let suggestionDays = 2

    /// One day: what is on and what it means, busy and free time within the active hours and,
    /// for today and tomorrow, STANDARD's suggestions.
    /// - Parameter includeTitles: entry titles and calendar names only when Claude may read the calendar.
    func dayContext(_ day: DayAvailability, suggestions: [DaySuggestion]?, includeTitles: Bool, activeHours: ActiveHours,
                    updatedAt: Date) -> BridgeRecord {
        let key = DayMath.dayKey(day.day, calendar: calendar)
        var p = Fields()
        p["date"] = .string(key)
        p["weekday"] = .string(Self.weekdayNames[calendar.component(.weekday, from: day.day) - 1])
        p["kind"] = .string(day.kind.rawValue)
        p["isFreeDay"] = .bool(day.isFreeDay)
        if includeTitles { p["freeBecause"] = nonEmpty(day.freeBecause) }
        p["activeHours"] = clockRange(activeHours)
        p["entries"] = .array(day.entries.map { entry in
            var e = Fields()
            e["eventId"] = .string(entry.id)
            if includeTitles {
                e["title"] = .string(entry.title)
                e["calendarName"] = nonEmpty(entry.calendarName)
            }
            e["start"] = date(entry.start)
            e["end"] = date(entry.end)
            e["isAllDay"] = .bool(entry.isAllDay)
            e["isRecurring"] = .bool(entry.isRecurring)
            e["category"] = .string(entry.category.rawValue)
            e["classifiedBy"] = .string(entry.source.rawValue)
            e["blocksTime"] = .bool(entry.blocksTime)
            e["ignoredBecause"] = entry.ignored.map { .string($0.rawValue) }
            return e.value
        })
        p["busy"] = .array(day.busy.map { span($0) })
        p["free"] = .array(day.free.map { span($0, minutes: true) })
        p["freeMinutes"] = .number(Double(day.freeMinutes))
        if let suggestions {
            // Mail stays on the device: its suggestion names who wrote.
            p["suggestions"] = .array(suggestions.filter { $0.kind != .mail }.map { s in
                var o = Fields()
                o["id"] = .string(s.id)
                o["kind"] = .string(s.kind.rawValue)
                o["refId"] = .string(s.refID)
                o["title"] = .string(s.title)
                o["start"] = date(s.interval.start)
                o["end"] = date(s.interval.end)
                o["minutes"] = .number(Double(s.minutes))
                o["reason"] = .string(s.reason)
                o["category"] = s.category.map { .string($0.rawValue) }
                return o.value
            })
        }
        return BridgeRecord(module: .planner, kind: .dayContext, id: key, updatedAt: updatedAt, payload: p.value)
    }

    /// The user's planning preferences: rules, own ideas, ideas they turned down or plan often.
    func planningProfile(_ profile: PlanningProfile, updatedAt: Date) -> BridgeRecord {
        var p = Fields()
        p["activeHours"] = clockRange(profile.activeHours)
        p["morningPlanner"] = .bool(profile.morningPlanner)
        p["morningPlannerUntil"] = .string(ActiveHours.clock(profile.morningPlannerUntil))
        p["suggestTasks"] = .bool(profile.suggestTasks)
        // What the user wants their days to be about: ideas of these kinds come first.
        p["focuses"] = strings(profile.focuses.map(\.rawValue))
        p["rules"] = .array(profile.rules.sorted { $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.value < $1.value }.map { rule in
            ["id": .string(rule.id.uuidString), "match": .string(rule.match.rawValue), "value": .string(rule.value),
             "category": .string(rule.category.rawValue), "origin": .string(rule.origin.rawValue)]
        })
        p["customIdeas"] = .array(profile.customIdeas.map { idea in
            var o = Fields()
            o["id"] = .string(idea.id)
            o["title"] = .string(idea.title)
            o["minutes"] = .number(Double(idea.minutes))
            o["category"] = .string(idea.category.rawValue)
            o["times"] = strings(idea.times.map(\.rawValue))
            o["freeDaysOnly"] = .bool(idea.freeDaysOnly)
            o["origin"] = .string(idea.origin.rawValue)
            o["notInterested"] = .bool(profile.notInterested.contains(idea.id))
            return o.value
        })
        p["notInterested"] = .array(profile.dislikedIdeas.map { ["id": .string($0.id), "title": .string($0.title)] })
        let often = profile.planned
            .filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .compactMap { id, count -> JSONValue? in
                guard let idea = profile.idea(id) else { return nil }
                return ["id": .string(id), "title": .string(idea.title), "count": .number(Double(count))]
            }
        p["oftenPlanned"] = .array(Array(often.prefix(10)))
        p["options"] = [
            "categories": strings(TimeCategory.allCases.map(\.rawValue)),
            "ideaCategories": strings(ActivityIdea.Category.allCases.map(\.rawValue)),
            "timesOfDay": strings(ActivityIdea.TimeOfDay.allCases.map(\.rawValue)),
            "focuses": strings(LifeFocus.allCases.map(\.rawValue)),
        ]
        return BridgeRecord(module: .planner, kind: .planningProfile, id: Self.planningProfileID, updatedAt: updatedAt, payload: p.value)
    }

    static let weekdayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    private func clockRange(_ hours: ActiveHours) -> JSONValue {
        ["start": .string(ActiveHours.clock(hours.startMinutes)), "end": .string(ActiveHours.clock(hours.endMinutes))]
    }

    private func span(_ interval: DateInterval, minutes: Bool = false) -> JSONValue {
        var o = Fields()
        o["start"] = date(interval.start)
        o["end"] = date(interval.end)
        if minutes { o["minutes"] = .number((interval.duration / 60).rounded()) }
        return o.value
    }
}
