import Foundation

/// A fullscreen page to leave open on a stand or desk.
public enum StandbyPage: String, Codable, CaseIterable, Sendable, Identifiable {
    case flipClock, weather, today, nextUp, dayProgress, worldClock, analogClock, prayer

    /// Pages shown before the user changes anything (prayer times only when chosen).
    public static let defaultPages: [StandbyPage] = allCases.filter { $0 != .prayer }

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .flipClock: "Flip clock"
        case .weather: "Weather & time"
        case .today: "Today's calendar"
        case .nextUp: "Next up"
        case .dayProgress: "Day progress"
        case .worldClock: "World clock"
        case .analogClock: "Analog clock"
        case .prayer: "Prayer times"
        }
    }

    public var symbol: String {
        switch self {
        case .flipClock: "clock"
        case .weather: "cloud.sun"
        case .today: "calendar"
        case .nextUp: "arrow.right.circle"
        case .dayProgress: "chart.pie"
        case .worldClock: "globe"
        case .analogClock: "clock.circle"
        case .prayer: "sun.horizon"
        }
    }
}

/// The device's charging state, as UIKit reports it.
public enum PowerState: Sendable, Equatable {
    case unknown, unplugged, charging, full
}

public enum StandbyPowerAction: Sendable, Equatable {
    case open, close
}

/// How the standby screens look. Device only. Decoding is tolerant so new fields can be added.
public struct StandbySettings: Codable, Hashable, Sendable {
    /// Shown pages in order.
    public var pages: [StandbyPage]
    public var showsSeconds: Bool
    /// Dims the screen and turns it red at night so it does not light up the room.
    public var nightDim: Bool
    public var nightStartHour: Int
    public var nightEndHour: Int
    /// IANA time zone identifiers for the world clock.
    public var worldClockZones: [String]
    /// Opens standby when the device is plugged in while STANDARD is open. (When the app is
    /// closed, a Shortcuts automation does it; see Settings → Standby.)
    public var openWhenCharging: Bool
    /// Closes standby again when the device is taken off the charger.
    public var closeWhenUnplugged: Bool
    /// iPhone shows standby sideways, also with Portrait Orientation Lock on.
    public var alwaysLandscape: Bool

    public init(pages: [StandbyPage] = StandbyPage.defaultPages, showsSeconds: Bool = false, nightDim: Bool = true,
                nightStartHour: Int = 22, nightEndHour: Int = 7,
                worldClockZones: [String] = ["Europe/London", "America/New_York", "Asia/Tokyo"],
                openWhenCharging: Bool = false, closeWhenUnplugged: Bool = true, alwaysLandscape: Bool = true) {
        self.pages = pages
        self.showsSeconds = showsSeconds
        self.nightDim = nightDim
        self.nightStartHour = nightStartHour
        self.nightEndHour = nightEndHour
        self.worldClockZones = worldClockZones
        self.openWhenCharging = openWhenCharging
        self.closeWhenUnplugged = closeWhenUnplugged
        self.alwaysLandscape = alwaysLandscape
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = StandbySettings()
        // Unknown pages from a newer version are skipped instead of failing the whole value.
        let raw = (try? c.decodeIfPresent([String].self, forKey: .pages)) ?? nil
        pages = raw.map { $0.compactMap(StandbyPage.init(rawValue:)) } ?? d.pages
        showsSeconds = (try? c.decodeIfPresent(Bool.self, forKey: .showsSeconds)) ?? nil ?? d.showsSeconds
        nightDim = (try? c.decodeIfPresent(Bool.self, forKey: .nightDim)) ?? nil ?? d.nightDim
        nightStartHour = (try? c.decodeIfPresent(Int.self, forKey: .nightStartHour)) ?? nil ?? d.nightStartHour
        nightEndHour = (try? c.decodeIfPresent(Int.self, forKey: .nightEndHour)) ?? nil ?? d.nightEndHour
        worldClockZones = ((try? c.decodeIfPresent([String].self, forKey: .worldClockZones)) ?? nil ?? d.worldClockZones)
            .filter { TimeZone(identifier: $0) != nil }
        openWhenCharging = (try? c.decodeIfPresent(Bool.self, forKey: .openWhenCharging)) ?? nil ?? d.openWhenCharging
        closeWhenUnplugged = (try? c.decodeIfPresent(Bool.self, forKey: .closeWhenUnplugged)) ?? nil ?? d.closeWhenUnplugged
        alwaysLandscape = (try? c.decodeIfPresent(Bool.self, forKey: .alwaysLandscape)) ?? nil ?? d.alwaysLandscape
    }

    /// The pages standby shows when opened at `requested`: the enabled pages, plus the
    /// requested one at the end when it is switched off (a shortcut can open any page).
    public func shownPages(requested: StandbyPage?) -> [StandbyPage] {
        let enabled = pages.isEmpty ? [StandbyPage.flipClock] : pages
        guard let requested, !enabled.contains(requested) else { return enabled }
        return enabled + [requested]
    }

    /// What a change of the charging state means for standby, if anything. Only real changes
    /// count: a state read for the first time (`unknown` before) never opens or closes it.
    public func powerAction(from old: PowerState, to new: PowerState, isShowing: Bool) -> StandbyPowerAction? {
        switch (old, new) {
        case (.unplugged, .charging), (.unplugged, .full):
            return openWhenCharging && !isShowing ? .open : nil
        case (.charging, .unplugged), (.full, .unplugged):
            return closeWhenUnplugged && isShowing ? .close : nil
        default:
            return nil
        }
    }

    public func isEnabled(_ page: StandbyPage) -> Bool { pages.contains(page) }

    public mutating func setEnabled(_ page: StandbyPage, _ on: Bool) {
        if on {
            guard !pages.contains(page) else { return }
            let order = StandbyPage.allCases
            let index = pages.firstIndex { order.firstIndex(of: $0)! > order.firstIndex(of: page)! } ?? pages.endIndex
            pages.insert(page, at: index)
        } else if pages.count > 1 {
            pages.removeAll { $0 == page }
        }
    }

    /// Whether `date` falls in the night window (which may cross midnight).
    public func isNight(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard nightDim, nightStartHour != nightEndHour else { return false }
        let hour = calendar.component(.hour, from: date)
        return nightStartHour < nightEndHour
            ? (nightStartHour..<nightEndHour).contains(hour)
            : hour >= nightStartHour || hour < nightEndHour
    }

    /// Fraction of the day between `start` and `end` hours that has passed, 0...1.
    public static func dayProgress(_ date: Date, startHour: Int = 0, endHour: Int = 24, calendar: Calendar = .current) -> Double {
        let day = calendar.startOfDay(for: date)
        let start = day.addingTimeInterval(Double(startHour) * 3600)
        let end = day.addingTimeInterval(Double(max(endHour, startHour + 1)) * 3600)
        return min(1, max(0, date.timeIntervalSince(start) / end.timeIntervalSince(start)))
    }
}
