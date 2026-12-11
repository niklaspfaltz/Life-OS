import Foundation

/// Ways to keep screen time in check. The user picks any of them; none blocks apps by force
/// (that needs Apple's Family Controls entitlement), each one works on a plain install.
public enum ScreenTimeMethod: String, Codable, CaseIterable, Sendable, Identifiable {
    case dailyLimit, mindfulPause, phoneFree, bedtime, weeklyCheckIn

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dailyLimit: "Daily limit"
        case .mindfulPause: "Mindful pause"
        case .phoneFree: "Phone-free times"
        case .bedtime: "Screens off at bedtime"
        case .weeklyCheckIn: "Weekly check-in"
        }
    }

    public var detail: String {
        switch self {
        case .dailyLimit: "Set a goal and log your daily total from iOS Screen Time; STANDARD shows the trend."
        case .mindfulPause: "A Shortcuts automation opens a short breathing pause before apps you choose."
        case .phoneFree: "Reminders when a phone-free time starts, e.g. dinner or homework."
        case .bedtime: "A reminder to put the phone away before you sleep."
        case .weeklyCheckIn: "Once a week: log the week and compare with the last."
        }
    }

    public var symbol: String {
        switch self {
        case .dailyLimit: "hourglass"
        case .mindfulPause: "wind"
        case .phoneFree: "iphone.slash"
        case .bedtime: "moon.zzz"
        case .weeklyCheckIn: "calendar.badge.checkmark"
        }
    }
}

/// An app the mindful pause covers. `urlScheme` lets "Continue" open the app again.
public struct PausedApp: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var urlScheme: String?
    public var id: String { name.lowercased() }

    public init(name: String, urlScheme: String? = nil) {
        self.name = name
        self.urlScheme = urlScheme
    }

    /// Popular apps with their public URL schemes.
    public static let suggestions: [PausedApp] = [
        PausedApp(name: "Instagram", urlScheme: "instagram://"),
        PausedApp(name: "TikTok", urlScheme: "snssdk1233://"),
        PausedApp(name: "YouTube", urlScheme: "youtube://"),
        PausedApp(name: "Snapchat", urlScheme: "snapchat://"),
        PausedApp(name: "X", urlScheme: "twitter://"),
        PausedApp(name: "Reddit", urlScheme: "reddit://"),
        PausedApp(name: "Facebook", urlScheme: "fb://"),
        PausedApp(name: "WhatsApp", urlScheme: "whatsapp://"),
        PausedApp(name: "Netflix", urlScheme: "nflx://"),
        PausedApp(name: "Twitch", urlScheme: "twitch://"),
    ]
}

/// A recurring time without the phone. Minutes after midnight; an end before the start runs past midnight.
public struct PhoneFreeWindow: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var startMinutes: Int
    public var endMinutes: Int
    /// 1 = Sunday … 7 = Saturday; empty means every day.
    public var weekdays: Set<Int>

    public init(id: UUID = UUID(), name: String, startMinutes: Int, endMinutes: Int, weekdays: Set<Int> = []) {
        self.id = id
        self.name = name
        self.startMinutes = startMinutes
        self.endMinutes = endMinutes
        self.weekdays = weekdays
    }

    func applies(onWeekday weekday: Int) -> Bool { weekdays.isEmpty || weekdays.contains(weekday) }

    /// Whether `date` falls inside the window (a window past midnight belongs to the day it started).
    public func contains(_ date: Date, calendar: Calendar) -> Bool {
        let minutes = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        let weekday = calendar.component(.weekday, from: date)
        if startMinutes <= endMinutes {
            return applies(onWeekday: weekday) && minutes >= startMinutes && minutes < endMinutes
        }
        if minutes >= startMinutes { return applies(onWeekday: weekday) }
        if minutes < endMinutes {
            let previous = weekday == 1 ? 7 : weekday - 1
            return applies(onWeekday: previous)
        }
        return false
    }
}

/// Outcomes of mindful pauses on one day.
public struct PauseTally: Codable, Hashable, Sendable {
    public var continued: Int = 0
    public var stopped: Int = 0
    public var total: Int { continued + stopped }
    public init(continued: Int = 0, stopped: Int = 0) {
        self.continued = continued
        self.stopped = stopped
    }
}

/// Screen time settings and logs. Device only. Decoding is tolerant so fields can be added.
public struct ScreenTimeSettings: Codable, Hashable, Sendable {
    public var methods: Set<ScreenTimeMethod>
    public var dailyGoalMinutes: Int
    /// Day key → minutes, as the user read them in iOS Screen Time.
    public var logs: [String: Int]
    /// When the daily-limit reminder asks for today's total.
    public var logReminderMinutes: Int
    public var pausedApps: [PausedApp]
    public var pauseSeconds: Int
    /// After "Continue", how long the same app opens without another pause.
    public var graceMinutes: Int
    /// Day key → outcomes.
    public var pauses: [String: PauseTally]
    /// App id → when the user last chose to continue.
    public var continuedAt: [String: Date]
    public var windows: [PhoneFreeWindow]
    public var bedtimeMinutes: Int
    /// 1 = Sunday … 7 = Saturday.
    public var checkInWeekday: Int
    public var checkInMinutes: Int

    public init(methods: Set<ScreenTimeMethod> = [], dailyGoalMinutes: Int = 180, logs: [String: Int] = [:],
                logReminderMinutes: Int = 21 * 60 + 30, pausedApps: [PausedApp] = [], pauseSeconds: Int = 10,
                graceMinutes: Int = 10, pauses: [String: PauseTally] = [:], continuedAt: [String: Date] = [:],
                windows: [PhoneFreeWindow] = [PhoneFreeWindow(name: "Dinner", startMinutes: 18 * 60 + 30, endMinutes: 19 * 60 + 30)],
                bedtimeMinutes: Int = 22 * 60 + 30, checkInWeekday: Int = 1, checkInMinutes: Int = 19 * 60) {
        self.methods = methods
        self.dailyGoalMinutes = dailyGoalMinutes
        self.logs = logs
        self.logReminderMinutes = logReminderMinutes
        self.pausedApps = pausedApps
        self.pauseSeconds = pauseSeconds
        self.graceMinutes = graceMinutes
        self.pauses = pauses
        self.continuedAt = continuedAt
        self.windows = windows
        self.bedtimeMinutes = bedtimeMinutes
        self.checkInWeekday = checkInWeekday
        self.checkInMinutes = checkInMinutes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ScreenTimeSettings()
        let rawMethods = (try? c.decodeIfPresent([String].self, forKey: .methods)) ?? nil
        methods = rawMethods.map { Set($0.compactMap(ScreenTimeMethod.init(rawValue:))) } ?? d.methods
        dailyGoalMinutes = (try? c.decodeIfPresent(Int.self, forKey: .dailyGoalMinutes)) ?? nil ?? d.dailyGoalMinutes
        logs = (try? c.decodeIfPresent([String: Int].self, forKey: .logs)) ?? nil ?? d.logs
        logReminderMinutes = (try? c.decodeIfPresent(Int.self, forKey: .logReminderMinutes)) ?? nil ?? d.logReminderMinutes
        pausedApps = (try? c.decodeIfPresent([PausedApp].self, forKey: .pausedApps)) ?? nil ?? d.pausedApps
        pauseSeconds = (try? c.decodeIfPresent(Int.self, forKey: .pauseSeconds)) ?? nil ?? d.pauseSeconds
        graceMinutes = (try? c.decodeIfPresent(Int.self, forKey: .graceMinutes)) ?? nil ?? d.graceMinutes
        pauses = (try? c.decodeIfPresent([String: PauseTally].self, forKey: .pauses)) ?? nil ?? d.pauses
        continuedAt = (try? c.decodeIfPresent([String: Date].self, forKey: .continuedAt)) ?? nil ?? d.continuedAt
        windows = (try? c.decodeIfPresent([PhoneFreeWindow].self, forKey: .windows)) ?? nil ?? d.windows
        bedtimeMinutes = (try? c.decodeIfPresent(Int.self, forKey: .bedtimeMinutes)) ?? nil ?? d.bedtimeMinutes
        checkInWeekday = (try? c.decodeIfPresent(Int.self, forKey: .checkInWeekday)) ?? nil ?? d.checkInWeekday
        checkInMinutes = (try? c.decodeIfPresent(Int.self, forKey: .checkInMinutes)) ?? nil ?? d.checkInMinutes
    }

    public func uses(_ method: ScreenTimeMethod) -> Bool { methods.contains(method) }

    // MARK: Logs

    public func minutes(on day: Date, calendar: Calendar) -> Int? { logs[DayMath.dayKey(day, calendar: calendar)] }

    public mutating func log(_ minutes: Int?, on day: Date, calendar: Calendar) {
        let key = DayMath.dayKey(day, calendar: calendar)
        logs[key] = minutes.map { min(max($0, 0), 24 * 60) }
        prune(before: day.addingTimeInterval(-400 * 86_400), calendar: calendar)
    }

    /// The seven days ending with `day`, oldest first.
    public func week(endingOn day: Date, calendar: Calendar) -> [(day: Date, minutes: Int?)] {
        let end = calendar.startOfDay(for: day)
        return (0..<7).reversed().map { back in
            let d = DayMath.addDays(-back, to: end, calendar: calendar)
            return (d, minutes(on: d, calendar: calendar))
        }
    }

    /// Average of the logged days among the seven ending with `day`.
    public func average(weekEndingOn day: Date, calendar: Calendar) -> Int? {
        let values = week(endingOn: day, calendar: calendar).compactMap(\.minutes)
        guard !values.isEmpty else { return nil }
        return Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }

    /// Change of the weekly average against the week before, as a fraction (−0.2 = 20 % less).
    public func trend(weekEndingOn day: Date, calendar: Calendar) -> Double? {
        guard let now = average(weekEndingOn: day, calendar: calendar),
              let before = average(weekEndingOn: DayMath.addDays(-7, to: day, calendar: calendar), calendar: calendar),
              before > 0 else { return nil }
        return Double(now - before) / Double(before)
    }

    /// Logged days in a row, back from today (or yesterday when today is not logged yet), within the goal.
    public func streakWithinGoal(today: Date, calendar: Calendar) -> Int {
        var day = calendar.startOfDay(for: today)
        if minutes(on: day, calendar: calendar) == nil { day = DayMath.addDays(-1, to: day, calendar: calendar) }
        var count = 0
        while let value = minutes(on: day, calendar: calendar), value <= dailyGoalMinutes {
            count += 1
            day = DayMath.addDays(-1, to: day, calendar: calendar)
        }
        return count
    }

    // MARK: Mindful pause

    public func pausedApp(named name: String) -> PausedApp? {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
        return pausedApps.first { $0.id == key }
    }

    /// Whether opening `app` now should show the pause (not right after the user chose to continue).
    public func shouldPause(_ appName: String, now: Date) -> Bool {
        guard uses(.mindfulPause) else { return false }
        let key = appName.trimmingCharacters(in: .whitespaces).lowercased()
        if let last = continuedAt[key], now.timeIntervalSince(last) < Double(graceMinutes) * 60, now >= last { return false }
        return true
    }

    public mutating func recordPause(_ appName: String, continued: Bool, at now: Date, calendar: Calendar) {
        let key = DayMath.dayKey(now, calendar: calendar)
        var tally = pauses[key] ?? PauseTally()
        if continued {
            tally.continued += 1
            continuedAt[appName.trimmingCharacters(in: .whitespaces).lowercased()] = now
        } else {
            tally.stopped += 1
        }
        pauses[key] = tally
        prune(before: now.addingTimeInterval(-400 * 86_400), calendar: calendar)
    }

    public func pauseTally(on day: Date, calendar: Calendar) -> PauseTally {
        pauses[DayMath.dayKey(day, calendar: calendar)] ?? PauseTally()
    }

    // MARK: Phone-free

    public func activeWindow(at now: Date, calendar: Calendar) -> PhoneFreeWindow? {
        guard uses(.phoneFree) else { return nil }
        return windows.first { $0.contains(now, calendar: calendar) }
    }

    // MARK: Reminders

    public struct Reminder: Hashable, Sendable {
        public let id: String
        public let date: Date
        public let title: String
        public let body: String
        public let opensLog: Bool
    }

    /// Reminders for the chosen methods over the next `days` days.
    public func reminders(from now: Date, days: Int = 3, calendar: Calendar) -> [Reminder] {
        var result: [Reminder] = []
        let start = calendar.startOfDay(for: now)
        for offset in 0..<days {
            let day = DayMath.addDays(offset, to: start, calendar: calendar)
            let key = DayMath.dayKey(day, calendar: calendar)
            let weekday = calendar.component(.weekday, from: day)
            func add(_ id: String, _ minutes: Int, _ title: String, _ body: String, opensLog: Bool = false) {
                let date = DayMath.date(on: day, minutesSinceMidnight: minutes, calendar: calendar)
                guard date > now else { return }
                result.append(Reminder(id: "\(id).\(key)", date: date, title: title, body: body, opensLog: opensLog))
            }
            if uses(.dailyLimit), logs[key] == nil {
                add("log", logReminderMinutes, "Screen time today", "Check iOS Screen Time and log today's total.", opensLog: true)
            }
            if uses(.phoneFree) {
                for window in windows where window.applies(onWeekday: weekday) {
                    add("free.\(window.id.uuidString)", window.startMinutes, "Phone-free: \(window.name)",
                        "Put the phone away until \(Self.clock(window.endMinutes)).")
                }
            }
            if uses(.bedtime) {
                add("bed", bedtimeMinutes, "Screens off", "Time to put the phone away for the night.")
            }
            if uses(.weeklyCheckIn), weekday == checkInWeekday {
                add("week", checkInMinutes, "Screen time check-in", "Log this week from iOS Screen Time and see how it went.", opensLog: true)
            }
        }
        return result.sorted { $0.date < $1.date }
    }

    public static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", (minutes / 60) % 24, minutes % 60)
    }

    public static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    private mutating func prune(before cutoff: Date, calendar: Calendar) {
        let key = DayMath.dayKey(cutoff, calendar: calendar)
        logs = logs.filter { $0.key >= key }
        pauses = pauses.filter { $0.key >= key }
    }
}
