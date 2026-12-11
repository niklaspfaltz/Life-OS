import Foundation

/// The user's faith, for prayer reminders. Sensitive: kept on the device only, never sent to
/// Claude or STANDARD's servers, and "Prefer not to say" is the default.
public enum Faith: String, Codable, CaseIterable, Sendable, Identifiable {
    case notSaying, nonReligious, christian, muslim, jewish, hindu, buddhist, sikh, spiritual, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .notSaying: "Prefer not to say"
        case .nonReligious: "None (atheist or agnostic)"
        case .christian: "Christian"
        case .muslim: "Muslim"
        case .jewish: "Jewish"
        case .hindu: "Hindu"
        case .buddhist: "Buddhist"
        case .sikh: "Sikh"
        case .spiritual: "Spiritual"
        case .other: "Another faith"
        }
    }

    /// Whether prayer features are offered at all.
    public var hasPractice: Bool { self != .notSaying && self != .nonReligious }

    /// Word used in the interface.
    public var practiceWord: String {
        switch self {
        case .buddhist, .spiritual: "Meditation"
        default: "Prayer"
        }
    }

    /// Suggested times; the user can switch each on or off, change and add more.
    public var presetSlots: [PrayerSlot] {
        switch self {
        case .notSaying, .nonReligious: []
        case .christian: [
            PrayerSlot(name: "Morning prayer", rule: .fixed(minutes: 7 * 60)),
            PrayerSlot(name: "Angelus", rule: .fixed(minutes: 12 * 60), isOn: false),
            PrayerSlot(name: "Evening prayer", rule: .fixed(minutes: 21 * 60 + 30)),
            PrayerSlot(name: "Sunday service", rule: .fixed(minutes: 9 * 60 + 30), weekday: 1),
        ]
        case .muslim: [
            PrayerSlot(name: "Fajr", rule: .solar(.dawn, offsetMinutes: 0)),
            PrayerSlot(name: "Dhuhr", rule: .solar(.noon, offsetMinutes: 2)),
            PrayerSlot(name: "Asr", rule: .solar(.afternoon, offsetMinutes: 0)),
            PrayerSlot(name: "Maghrib", rule: .solar(.sunset, offsetMinutes: 1)),
            PrayerSlot(name: "Isha", rule: .solar(.nightfall, offsetMinutes: 0)),
            PrayerSlot(name: "Jumu'ah", rule: .solar(.noon, offsetMinutes: 30), weekday: 6, isOn: false),
        ]
        case .jewish: [
            PrayerSlot(name: "Shacharit", rule: .solar(.sunrise, offsetMinutes: 30)),
            PrayerSlot(name: "Mincha", rule: .solar(.sunset, offsetMinutes: -45)),
            PrayerSlot(name: "Maariv", rule: .solar(.sunset, offsetMinutes: 45)),
            PrayerSlot(name: "Shabbat candles", rule: .solar(.sunset, offsetMinutes: -18), weekday: 6),
        ]
        case .hindu: [
            PrayerSlot(name: "Morning sandhya", rule: .solar(.sunrise, offsetMinutes: 0)),
            PrayerSlot(name: "Midday sandhya", rule: .solar(.noon, offsetMinutes: 0), isOn: false),
            PrayerSlot(name: "Evening sandhya", rule: .solar(.sunset, offsetMinutes: 0)),
        ]
        case .buddhist: [
            PrayerSlot(name: "Morning meditation", rule: .fixed(minutes: 6 * 60 + 30)),
            PrayerSlot(name: "Evening chanting", rule: .fixed(minutes: 20 * 60)),
        ]
        case .sikh: [
            PrayerSlot(name: "Nitnem (Amrit Vela)", rule: .solar(.dawn, offsetMinutes: 0)),
            PrayerSlot(name: "Rehras Sahib", rule: .solar(.sunset, offsetMinutes: 0)),
            PrayerSlot(name: "Kirtan Sohila", rule: .fixed(minutes: 22 * 60)),
        ]
        case .spiritual, .other: [
            PrayerSlot(name: "Morning moment", rule: .fixed(minutes: 7 * 60)),
            PrayerSlot(name: "Evening moment", rule: .fixed(minutes: 21 * 60)),
        ]
        }
    }
}

/// One daily (or weekly) time to pray, meditate or pause.
public struct PrayerSlot: Codable, Hashable, Sendable, Identifiable {
    public enum Rule: Codable, Hashable, Sendable {
        case fixed(minutes: Int)
        case solar(SolarEvent, offsetMinutes: Int)
    }

    public var id: UUID
    public var name: String
    public var rule: Rule
    /// 1 = Sunday … 7 = Saturday; nil for every day.
    public var weekday: Int?
    public var isOn: Bool

    public init(id: UUID = UUID(), name: String, rule: Rule, weekday: Int? = nil, isOn: Bool = true) {
        self.id = id
        self.name = name
        self.rule = rule
        self.weekday = weekday
        self.isOn = isOn
    }

    public var needsPlace: Bool { if case .solar = rule { true } else { false } }

    public var ruleText: String {
        switch rule {
        case .fixed: return weekday == nil ? "Every day" : "Weekly"
        case .solar(let event, let offset):
            let base = event.title
            guard offset != 0 else { return base }
            return offset > 0 ? "\(offset) min after \(base.lowercased())" : "\(-offset) min before \(base.lowercased())"
        }
    }
}

/// Faith settings. Device only. Decoding is tolerant so fields can be added later.
public struct FaithSettings: Codable, Hashable, Sendable {
    public var faith: Faith
    public var slots: [PrayerSlot]
    public var remindersOn: Bool
    /// Adds a prayer step to the morning planner.
    public var morningPrayer: Bool
    /// A personal prayer or intention shown in the morning step.
    public var intention: String
    public var method: PrayerCalculationMethod
    public var hanafiAfternoon: Bool
    /// Where sun-based times are for; nil uses the weather place.
    public var place: Place?
    /// Days (yyyy-MM-dd) the morning prayer was marked done.
    public var prayedDays: Set<String>

    public init(faith: Faith = .notSaying, slots: [PrayerSlot] = [], remindersOn: Bool = false, morningPrayer: Bool = false,
                intention: String = "", method: PrayerCalculationMethod = .muslimWorldLeague, hanafiAfternoon: Bool = false,
                place: Place? = nil, prayedDays: Set<String> = []) {
        self.faith = faith
        self.slots = slots
        self.remindersOn = remindersOn
        self.morningPrayer = morningPrayer
        self.intention = intention
        self.method = method
        self.hanafiAfternoon = hanafiAfternoon
        self.place = place
        self.prayedDays = prayedDays
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FaithSettings()
        faith = ((try? c.decodeIfPresent(Faith.self, forKey: .faith)) ?? nil) ?? d.faith
        slots = ((try? c.decodeIfPresent([PrayerSlot].self, forKey: .slots)) ?? nil) ?? d.slots
        remindersOn = ((try? c.decodeIfPresent(Bool.self, forKey: .remindersOn)) ?? nil) ?? d.remindersOn
        morningPrayer = ((try? c.decodeIfPresent(Bool.self, forKey: .morningPrayer)) ?? nil) ?? d.morningPrayer
        intention = ((try? c.decodeIfPresent(String.self, forKey: .intention)) ?? nil) ?? d.intention
        method = ((try? c.decodeIfPresent(PrayerCalculationMethod.self, forKey: .method)) ?? nil) ?? d.method
        hanafiAfternoon = ((try? c.decodeIfPresent(Bool.self, forKey: .hanafiAfternoon)) ?? nil) ?? d.hanafiAfternoon
        place = (try? c.decodeIfPresent(Place.self, forKey: .place)) ?? nil
        prayedDays = ((try? c.decodeIfPresent(Set<String>.self, forKey: .prayedDays)) ?? nil) ?? d.prayedDays
    }

    public var isActive: Bool { faith.hasPractice }

    /// Switches faith; the times start from that faith's suggestions.
    public mutating func choose(_ newFaith: Faith) {
        guard newFaith != faith else { return }
        faith = newFaith
        slots = newFaith.presetSlots
        if !newFaith.hasPractice {
            remindersOn = false
            morningPrayer = false
        }
    }

    /// Today's (or `day`'s) times, in order. Sun-based slots are left out without a place.
    public func schedule(on day: Date, place fallback: Place?, calendar: Calendar = .current) -> [(slot: PrayerSlot, time: Date)] {
        guard isActive else { return [] }
        let weekday = calendar.component(.weekday, from: day)
        let where_ = place ?? fallback
        var solar: SolarTimes?
        if let where_, slots.contains(where: { $0.needsPlace }) {
            solar = SolarTimes.compute(day: day, latitude: where_.latitude, longitude: where_.longitude, method: method,
                                       hanafiAfternoon: hanafiAfternoon, calendar: calendar)
        }
        let start = calendar.startOfDay(for: day)
        return slots.compactMap { slot -> (slot: PrayerSlot, time: Date)? in
            guard slot.isOn, slot.weekday == nil || slot.weekday == weekday else { return nil }
            switch slot.rule {
            case .fixed(let minutes):
                guard let time = calendar.date(byAdding: .minute, value: minutes, to: start) else { return nil }
                return (slot, time)
            case .solar(let event, let offset):
                guard let base = solar?.time(of: event) else { return nil }
                return (slot, base.addingTimeInterval(TimeInterval(offset * 60)))
            }
        }
        .sorted { $0.time < $1.time }
    }

    /// The next time from `now`, looking up to two days ahead.
    public func next(after now: Date, place fallback: Place?, calendar: Calendar = .current) -> (slot: PrayerSlot, time: Date)? {
        for offset in 0..<3 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
            if let hit = schedule(on: day, place: fallback, calendar: calendar).first(where: { $0.time > now }) { return hit }
        }
        return nil
    }

    /// Reminder times for the next `days` days.
    public func reminders(from now: Date, days: Int = 3, place fallback: Place?, calendar: Calendar = .current)
        -> [(id: String, slot: PrayerSlot, time: Date)] {
        guard isActive, remindersOn else { return [] }
        var result: [(id: String, slot: PrayerSlot, time: Date)] = []
        for offset in 0..<days {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
            for item in schedule(on: day, place: fallback, calendar: calendar) where item.time > now {
                result.append(("\(item.slot.id.uuidString).\(DayMath.dayKey(day, calendar: calendar))", item.slot, item.time))
            }
        }
        return result
    }

    /// Whether any switched-on time needs a place that is missing.
    public func missingPlace(fallback: Place?) -> Bool {
        place == nil && fallback == nil && slots.contains { $0.isOn && $0.needsPlace }
    }

    /// Consecutive days, up to today, with the morning prayer marked done.
    public func streak(today: Date, calendar: Calendar = .current) -> Int {
        var count = 0
        var day = today
        if !prayedDays.contains(DayMath.dayKey(day, calendar: calendar)) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day) else { return 0 }
            day = yesterday
        }
        while prayedDays.contains(DayMath.dayKey(day, calendar: calendar)) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return count
    }
}
