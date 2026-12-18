import Foundation

/// Mirror records of the free-time log (docs/BRIDGE.md): one `free_time_entry` per activity
/// and day, the `free_time_profile` with the ratings and a `free_time_day` with each recent
/// day's split. Claude reads them with `get_free_time`.
public extension BridgePayloadBuilder {
    static let freeTimeProfileID = "current"

    func freeTimeEntry(_ entry: FreeTimeEntrySnapshot) -> BridgeRecord {
        var p = Fields()
        p["date"] = .string(DayMath.dayKey(entry.day, calendar: calendar))
        p["activity"] = .string(entry.activity)
        p["minutes"] = .number(Double(entry.minutes))
        p["createdAt"] = date(entry.createdAt)
        p["updatedAt"] = date(entry.updatedAt)
        return BridgeRecord(module: .freeTime, kind: .freeTimeEntry, id: entry.id.uuidString, updatedAt: entry.updatedAt, payload: p.value)
    }

    /// Which activities count as productive, and who decided.
    func freeTimeProfile(_ profile: FreeTimeProfile, updatedAt: Date) -> BridgeRecord {
        var p = Fields()
        p["ratings"] = .array(profile.ratings.sorted { $0.id < $1.id }.map { rating in
            var o = Fields()
            o["activity"] = .string(rating.activity)
            o["rating"] = .string(rating.rating.rawValue)
            o["reason"] = nonEmpty(rating.reason)
            o["ratedBy"] = .string(rating.origin.rawValue)
            o["updatedAt"] = date(rating.updatedAt)
            return o.value
        })
        p["options"] = ["ratings": strings(FreeTimeRating.allCases.map(\.rawValue))]
        return BridgeRecord(module: .freeTime, kind: .freeTimeProfile, id: Self.freeTimeProfileID, updatedAt: updatedAt, payload: p.value)
    }

    /// How one day's active hours split (`FreeTimeDayOverview`). What is logged comes from the
    /// entries; focus labels only with Focus access; the day's screen time is not shared.
    func freeTimeDay(_ overview: FreeTimeDayOverview, includeFocusLabels: Bool, updatedAt: Date) -> BridgeRecord {
        let key = DayMath.dayKey(overview.day, calendar: calendar)
        var p = Fields()
        p["date"] = .string(key)
        p["activeMinutes"] = .number(Double(overview.activeMinutes))
        p["calendarMinutes"] = .number(Double(overview.calendarMinutes))
        p["focusMinutes"] = .number(Double(overview.focusMinutes))
        if includeFocusLabels {
            p["focus"] = .array(overview.focus.map { ["label": .string($0.label), "minutes": .number(Double($0.minutes))] })
        }
        p["freeMinutes"] = .number(Double(overview.freeMinutes))
        return BridgeRecord(module: .freeTime, kind: .freeTimeDay, id: key, updatedAt: updatedAt, payload: p.value)
    }
}
