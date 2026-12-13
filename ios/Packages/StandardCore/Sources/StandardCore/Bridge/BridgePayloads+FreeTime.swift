import Foundation

/// Mirror records of the free-time log (docs/BRIDGE.md): one `free_time_entry` per activity
/// and day, and the `free_time_profile` with the ratings. Claude reads both with `get_free_time`.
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
}
