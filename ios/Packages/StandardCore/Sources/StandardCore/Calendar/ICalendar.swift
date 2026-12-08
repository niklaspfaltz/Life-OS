import Foundation

/// A calendar in iCalendar format (RFC 5545), as served by a subscription link (`webcal://`
/// or an `.ics` address from Google, Outlook, iCloud, Proton, schools, sports clubs or
/// holiday feeds). Read only: STANDARD shows these entries and never writes back.
public struct ICalendar: Hashable, Sendable {
    public var name: String?
    public var events: [ICSEvent]

    public init(name: String? = nil, events: [ICSEvent]) {
        self.name = name
        self.events = events
    }

    public static let maxBytes = 5 * 1024 * 1024
    public static let maxEvents = 20_000

    public struct ParseError: Error, Equatable, LocalizedError {
        public let message: String
        public init(_ message: String) { self.message = message }
        public var errorDescription: String? { message }
    }

    /// Parses a feed. Unknown properties are ignored; an event without a start is skipped.
    /// `calendar` supplies the time zone for floating times and all-day dates.
    public static func parse(_ text: String, calendar: Calendar) throws -> ICalendar {
        guard text.utf8.count <= maxBytes else { throw ParseError("The calendar is larger than 5 MB.") }
        let lines = unfold(text)
        guard lines.contains(where: { $0.uppercased().hasPrefix("BEGIN:VCALENDAR") }) else {
            throw ParseError("This link does not lead to a calendar (no iCalendar data).")
        }
        var name: String?
        var events: [ICSEvent] = []
        var current: [ContentLine]?
        var depth = 0  // nested components inside VEVENT (VALARM)
        for raw in lines {
            guard let line = ContentLine(raw) else { continue }
            switch (line.name, line.value.uppercased()) {
            case ("BEGIN", "VEVENT") where current == nil:
                current = []
            case ("END", "VEVENT") where current != nil && depth == 0:
                if let event = ICSEvent(lines: current ?? [], calendar: calendar) { events.append(event) }
                current = nil
                guard events.count <= maxEvents else { throw ParseError("The calendar has more than \(maxEvents) entries.") }
            case ("BEGIN", _) where current != nil:
                depth += 1
            case ("END", _) where current != nil && depth > 0:
                depth -= 1
            default:
                if current != nil, depth == 0 {
                    current?.append(line)
                } else if current == nil, line.name == "X-WR-CALNAME" {
                    name = unescape(line.value).trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return ICalendar(name: name?.isEmpty == true ? nil : name, events: events)
    }

    /// Occurrences that overlap `window`, recurring events expanded, cancelled ones and
    /// excluded dates left out, moved instances (RECURRENCE-ID) in place of the originals.
    public func occurrences(in window: DateInterval, calendar: Calendar) -> [ICSOccurrence] {
        var overrides: [String: [Date: ICSEvent]] = [:]
        for event in events where event.recurrenceID != nil {
            overrides[event.uid, default: [:]][event.recurrenceID!] = event
        }
        var result: [ICSOccurrence] = []
        for event in events where event.recurrenceID == nil {
            let moved = overrides[event.uid] ?? [:]
            for start in event.starts(overlapping: window, calendar: calendar) where moved[start] == nil {
                let occurrence = ICSOccurrence(event: event, start: start, end: start.addingTimeInterval(event.duration))
                if !event.isCancelled, occurrence.overlaps(window) { result.append(occurrence) }
            }
        }
        for (_, byStart) in overrides {
            for (_, event) in byStart where !event.isCancelled {
                let occurrence = ICSOccurrence(event: event, start: event.start, end: event.start.addingTimeInterval(event.duration))
                if occurrence.overlaps(window) { result.append(occurrence) }
            }
        }
        return result.sorted { $0.start != $1.start ? $0.start < $1.start : $0.event.summary < $1.event.summary }
    }

    // MARK: Lines

    /// Joins folded lines (a line starting with a space or tab continues the previous one).
    static func unfold(_ text: String) -> [String] {
        var lines: [String] = []
        for piece in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = piece.first, first == " " || first == "\t", !lines.isEmpty {
                lines[lines.count - 1] += piece.dropFirst()
            } else if !piece.isEmpty {
                lines.append(String(piece))
            }
        }
        return lines
    }

    static func unescape(_ value: String) -> String {
        var result = ""
        var escaping = false
        for character in value {
            if escaping {
                switch character {
                case "n", "N": result.append("\n")
                default: result.append(character)
                }
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        return result
    }
}

/// One `NAME;PARAM=value:VALUE` line.
struct ContentLine: Hashable, Sendable {
    let name: String
    let parameters: [String: String]
    let value: String

    init?(_ raw: String) {
        // The value starts at the first colon outside quotes.
        var inQuotes = false
        var split: String.Index?
        for index in raw.indices {
            let character = raw[index]
            if character == "\"" { inQuotes.toggle() }
            if character == ":" && !inQuotes { split = index; break }
        }
        guard let split else { return nil }
        let head = raw[..<split]
        value = String(raw[raw.index(after: split)...])
        var parts: [Substring] = []
        var start = head.startIndex
        inQuotes = false
        for index in head.indices {
            if head[index] == "\"" { inQuotes.toggle() }
            if head[index] == ";" && !inQuotes {
                parts.append(head[start..<index])
                start = head.index(after: index)
            }
        }
        parts.append(head[start...])
        name = parts.first.map { $0.uppercased() } ?? ""
        var parameters: [String: String] = [:]
        for part in parts.dropFirst() {
            let pair = part.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { continue }
            parameters[pair[0].uppercased()] = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        self.parameters = parameters
    }
}

/// One VEVENT.
public struct ICSEvent: Hashable, Sendable {
    public var uid: String
    public var summary: String
    public var location: String?
    public var notes: String?
    public var start: Date
    public var duration: TimeInterval
    public var isAllDay: Bool
    /// TRANSP:TRANSPARENT: the entry does not block time.
    public var isTransparent: Bool
    public var isCancelled: Bool
    public var recurrence: ICSRecurrence?
    public var exceptionDates: Set<Date>
    /// Set on a moved or changed instance of a recurring event: the start it replaces.
    public var recurrenceID: Date?
    /// The time zone the start was written in; recurrences keep its wall-clock time.
    public var timeZone: TimeZone

    init?(lines: [ContentLine], calendar: Calendar) {
        var uid: String?, summary = "", location: String?, notes: String?
        var start: (Date, Bool, TimeZone)?
        var end: Date?
        var duration: TimeInterval?
        var transparent = false, cancelled = false
        var rule: String?
        var exdates = Set<Date>()
        var recurrenceID: Date?
        for line in lines {
            switch line.name {
            case "UID": uid = line.value
            case "SUMMARY": summary = ICalendar.unescape(line.value)
            case "LOCATION": location = ICalendar.unescape(line.value)
            case "DESCRIPTION": notes = ICalendar.unescape(line.value)
            case "DTSTART": start = ICSDate.parse(line, calendar: calendar)
            case "DTEND": end = ICSDate.parse(line, calendar: calendar)?.0
            case "DURATION": duration = ICSDate.duration(line.value)
            case "TRANSP": transparent = line.value.uppercased() == "TRANSPARENT"
            case "STATUS": cancelled = line.value.uppercased() == "CANCELLED"
            case "RRULE": rule = line.value
            case "EXDATE":
                for piece in line.value.split(separator: ",") {
                    let single = ContentLine(name: line.name, parameters: line.parameters, value: String(piece))
                    if let date = ICSDate.parse(single, calendar: calendar)?.0 { exdates.insert(date) }
                }
            case "RECURRENCE-ID": recurrenceID = ICSDate.parse(line, calendar: calendar)?.0
            default: break
            }
        }
        guard let start else { return nil }
        let isAllDay = start.1
        self.uid = uid ?? "\(summary)|\(start.0.timeIntervalSince1970)"
        self.summary = summary.isEmpty ? "Untitled" : summary
        self.location = location?.isEmpty == true ? nil : location
        self.notes = notes?.isEmpty == true ? nil : notes
        self.start = start.0
        if let end, end > start.0 {
            self.duration = end.timeIntervalSince(start.0)
        } else if let duration, duration > 0 {
            self.duration = duration
        } else {
            self.duration = isAllDay ? 86_400 : 0
        }
        self.isAllDay = isAllDay
        isTransparent = transparent
        isCancelled = cancelled
        recurrence = rule.flatMap { ICSRecurrence($0, calendar: calendar) }
        exceptionDates = exdates
        self.recurrenceID = recurrenceID
        timeZone = start.2
    }

    /// Starts of this event (all of a series' instances, minus excluded dates) that can
    /// overlap `window`.
    func starts(overlapping window: DateInterval, calendar: Calendar) -> [Date] {
        guard let recurrence else {
            return [start]
        }
        var local = calendar
        local.timeZone = isAllDay ? calendar.timeZone : timeZone
        let earliest = window.start.addingTimeInterval(-max(duration, 1))
        return recurrence.starts(from: start, notBefore: earliest, until: window.end, calendar: local)
            .filter { $0 > earliest && !exceptionDates.contains($0) }
    }
}

extension ContentLine {
    init(name: String, parameters: [String: String], value: String) {
        self.name = name
        self.parameters = parameters
        self.value = value
    }
}

/// One instance of an event.
public struct ICSOccurrence: Hashable, Sendable {
    public let event: ICSEvent
    public let start: Date
    public let end: Date

    func overlaps(_ window: DateInterval) -> Bool {
        start < window.end && (end > window.start || (end == start && start >= window.start))
    }
}

/// Dates and durations in iCalendar form.
enum ICSDate {
    /// (date, all day, time zone it was written in).
    static func parse(_ line: ContentLine, calendar: Calendar) -> (Date, Bool, TimeZone)? {
        let value = line.value.trimmingCharacters(in: .whitespaces)
        let digits = value.filter(\.isNumber)
        if line.parameters["VALUE"]?.uppercased() == "DATE" || (value.count == 8 && digits.count == 8) {
            guard value.count >= 8, let y = Int(value.prefix(4)), let m = Int(value.dropFirst(4).prefix(2)),
                  let d = Int(value.dropFirst(6).prefix(2)),
                  let date = calendar.date(from: DateComponents(year: y, month: m, day: d)) else { return nil }
            return (date, true, calendar.timeZone)
        }
        // 20260610T090000, optionally followed by Z.
        guard value.count >= 15, let y = Int(value.prefix(4)), let m = Int(value.dropFirst(4).prefix(2)),
              let d = Int(value.dropFirst(6).prefix(2)), let h = Int(value.dropFirst(9).prefix(2)),
              let min = Int(value.dropFirst(11).prefix(2)), let s = Int(value.dropFirst(13).prefix(2)) else { return nil }
        let zone: TimeZone
        if value.hasSuffix("Z") || value.hasSuffix("z") {
            zone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
        } else if let id = line.parameters["TZID"] {
            zone = timeZone(named: id) ?? calendar.timeZone
        } else {
            zone = calendar.timeZone
        }
        var local = calendar
        local.timeZone = zone
        guard let date = local.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s)) else { return nil }
        return (date, false, zone)
    }

    /// IANA names, and the Windows names Outlook and Exchange write.
    static func timeZone(named raw: String) -> TimeZone? {
        let name = raw.hasPrefix("/") ? String(raw.dropFirst()) : raw
        if let zone = TimeZone(identifier: name) { return zone }
        if let mapped = windowsZones[name], let zone = TimeZone(identifier: mapped) { return zone }
        // Some feeds prefix IANA names with a vendor path, e.g. "/citadel.org/.../Europe/Berlin".
        let parts = name.split(separator: "/")
        if parts.count >= 2, let zone = TimeZone(identifier: parts.suffix(2).joined(separator: "/")) { return zone }
        return nil
    }

    static let windowsZones: [String: String] = [
        "W. Europe Standard Time": "Europe/Berlin",
        "Central Europe Standard Time": "Europe/Budapest",
        "Central European Standard Time": "Europe/Warsaw",
        "Romance Standard Time": "Europe/Paris",
        "GMT Standard Time": "Europe/London",
        "Greenwich Standard Time": "Atlantic/Reykjavik",
        "E. Europe Standard Time": "Europe/Chisinau",
        "FLE Standard Time": "Europe/Kiev",
        "GTB Standard Time": "Europe/Bucharest",
        "Russian Standard Time": "Europe/Moscow",
        "Turkey Standard Time": "Europe/Istanbul",
        "Eastern Standard Time": "America/New_York",
        "Central Standard Time": "America/Chicago",
        "Mountain Standard Time": "America/Denver",
        "Pacific Standard Time": "America/Los_Angeles",
        "Alaskan Standard Time": "America/Anchorage",
        "Hawaiian Standard Time": "Pacific/Honolulu",
        "Atlantic Standard Time": "America/Halifax",
        "E. South America Standard Time": "America/Sao_Paulo",
        "India Standard Time": "Asia/Kolkata",
        "China Standard Time": "Asia/Shanghai",
        "Tokyo Standard Time": "Asia/Tokyo",
        "Korea Standard Time": "Asia/Seoul",
        "Singapore Standard Time": "Asia/Singapore",
        "AUS Eastern Standard Time": "Australia/Sydney",
        "New Zealand Standard Time": "Pacific/Auckland",
        "Arabian Standard Time": "Asia/Dubai",
        "Israel Standard Time": "Asia/Jerusalem",
        "South Africa Standard Time": "Africa/Johannesburg",
        "UTC": "UTC",
    ]

    /// P1D, PT1H30M, P1W, -PT15M (negative durations are ignored).
    static func duration(_ value: String) -> TimeInterval? {
        var text = value.uppercased().trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("+") { text.removeFirst() }
        guard text.hasPrefix("P") else { return nil }
        var total: TimeInterval = 0
        var number = ""
        var inTime = false
        for character in text.dropFirst() {
            if character.isNumber { number.append(character); continue }
            if character == "T" { inTime = true; continue }
            guard let amount = Double(number) else { return nil }
            number = ""
            switch (character, inTime) {
            case ("W", _): total += amount * 7 * 86_400
            case ("D", _): total += amount * 86_400
            case ("H", true): total += amount * 3_600
            case ("M", true): total += amount * 60
            case ("S", true): total += amount
            default: return nil
            }
        }
        return total
    }
}

/// The RRULE subset feeds use: DAILY, WEEKLY, MONTHLY and YEARLY with INTERVAL, COUNT,
/// UNTIL, BYDAY (with ordinals for monthly), BYMONTHDAY and BYMONTH.
public struct ICSRecurrence: Hashable, Sendable {
    public enum Frequency: String, Sendable { case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY" }

    public var frequency: Frequency
    public var interval: Int
    public var count: Int?
    public var until: Date?
    /// (ordinal or nil, weekday 1 = Sunday … 7 = Saturday).
    public var byDay: [ByDay]
    public var byMonthDay: [Int]
    public var byMonth: [Int]

    public struct ByDay: Hashable, Sendable {
        public var ordinal: Int?
        public var weekday: Int
    }

    /// Safety net for malformed rules: no series yields more than this many instances.
    static let maxInstances = 5_000

    init?(_ text: String, calendar: Calendar) {
        var parts: [String: String] = [:]
        for piece in text.split(separator: ";") {
            let pair = piece.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { parts[pair[0].uppercased()] = String(pair[1]) }
        }
        guard let raw = parts["FREQ"], let frequency = Frequency(rawValue: raw.uppercased()) else { return nil }
        self.frequency = frequency
        interval = max(1, Int(parts["INTERVAL"] ?? "") ?? 1)
        count = parts["COUNT"].flatMap { Int($0) }.map { max(0, $0) }
        until = parts["UNTIL"].flatMap { ICSDate.parse(ContentLine(name: "UNTIL", parameters: [:], value: $0), calendar: calendar)?.0 }
        let days = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]
        byDay = (parts["BYDAY"] ?? "").split(separator: ",").compactMap { token in
            let text = token.trimmingCharacters(in: .whitespaces).uppercased()
            guard text.count >= 2, let weekday = days[String(text.suffix(2))] else { return nil }
            let prefix = text.dropLast(2)
            return ByDay(ordinal: prefix.isEmpty ? nil : Int(prefix), weekday: weekday)
        }
        byMonthDay = (parts["BYMONTHDAY"] ?? "").split(separator: ",").compactMap { Int($0) }.filter { $0 != 0 && abs($0) <= 31 }
        byMonth = (parts["BYMONTH"] ?? "").split(separator: ",").compactMap { Int($0) }.filter { (1...12).contains($0) }
    }

    /// Instance starts in order from `first`, up to `end` (exclusive), COUNT and UNTIL.
    /// `calendar` is in the series' time zone, so wall-clock times survive DST changes.
    /// Without COUNT, periods long before `notBefore` are skipped, so a series that began
    /// years ago still reaches today.
    func starts(from first: Date, notBefore: Date, until end: Date, calendar: Calendar) -> [Date] {
        let time = calendar.dateComponents([.hour, .minute, .second], from: first)
        let anchor = calendar.startOfDay(for: first)
        var result: [Date] = []
        var produced = 0
        var period = 0
        if count == nil, notBefore > first {
            let unit: Calendar.Component = switch frequency {
            case .daily: .day
            case .weekly: .weekOfYear
            case .monthly: .month
            case .yearly: .year
            }
            let elapsed = calendar.dateComponents([unit], from: anchor, to: notBefore).value(for: unit) ?? 0
            period = max(0, elapsed / interval - 1)
        }
        let lastPeriod = period + Self.maxInstances
        func at(_ day: Date) -> Date? {
            calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day)
        }
        func accept(_ candidates: [Date]) -> Bool {
            for date in candidates.sorted() where date >= first {
                if let until, date > until { return false }
                if let count, produced >= count { return false }
                if date >= end { return false }
                produced += 1
                result.append(date)
                if produced >= Self.maxInstances { return false }
            }
            return true
        }
        while period < lastPeriod {
            let candidates: [Date]
            switch frequency {
            case .daily:
                guard let day = calendar.date(byAdding: .day, value: period * interval, to: anchor) else { return result }
                candidates = (byMonth.isEmpty || byMonth.contains(calendar.component(.month, from: day))) ? [at(day)].compactMap { $0 } : []
            case .weekly:
                // Weeks start on Monday (the RFC default).
                let weekday = calendar.component(.weekday, from: anchor)
                let mondayOffset = (weekday + 5) % 7
                guard let weekStart = calendar.date(byAdding: .day, value: -mondayOffset + period * interval * 7, to: anchor) else { return result }
                let weekdays = byDay.isEmpty ? [weekday] : byDay.map(\.weekday)
                candidates = weekdays.compactMap { day in
                    calendar.date(byAdding: .day, value: (day + 5) % 7, to: weekStart).flatMap(at)
                }
            case .monthly:
                guard let month = calendar.date(byAdding: .month, value: period * interval,
                                                to: calendar.date(from: calendar.dateComponents([.year, .month], from: anchor)) ?? anchor)
                else { return result }
                candidates = days(inMonth: month, calendar: calendar, defaultDay: calendar.component(.day, from: anchor)).compactMap(at)
            case .yearly:
                let year = calendar.component(.year, from: anchor) + period * interval
                let months = byMonth.isEmpty ? [calendar.component(.month, from: anchor)] : byMonth
                candidates = months.flatMap { month -> [Date] in
                    guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { return [] }
                    let useDefault = byDay.isEmpty && byMonthDay.isEmpty
                    return days(inMonth: start, calendar: calendar,
                                defaultDay: useDefault ? calendar.component(.day, from: anchor) : nil).compactMap(at)
                }
            }
            if let firstCandidate = candidates.min(), firstCandidate >= end, period > 0 { break }
            if !accept(candidates) { break }
            period += 1
        }
        return result
    }

    /// Days of one month the rule picks: BYMONTHDAY, BYDAY (with ordinals like 2TU or -1FR)
    /// or the series' own day of the month (skipped in months that don't have it).
    private func days(inMonth month: Date, calendar: Calendar, defaultDay: Int?) -> [Date] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let length = range.count
        var picked: [Int] = []
        if !byMonthDay.isEmpty {
            picked = byMonthDay.map { $0 > 0 ? $0 : length + 1 + $0 }.filter { (1...length).contains($0) }
        } else if !byDay.isEmpty {
            let firstWeekday = calendar.component(.weekday, from: month)
            for rule in byDay {
                let firstMatch = 1 + (rule.weekday - firstWeekday + 7) % 7
                let all = Array(stride(from: firstMatch, through: length, by: 7))
                if let ordinal = rule.ordinal {
                    let index = ordinal > 0 ? ordinal - 1 : all.count + ordinal
                    if all.indices.contains(index) { picked.append(all[index]) }
                } else {
                    picked += all
                }
            }
        } else if let defaultDay, defaultDay <= length {
            picked = [defaultDay]
        }
        return Set(picked).sorted().compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
    }
}
