import Foundation

// MARK: - Look

/// Light, dark or the system setting.
public enum AppearancePreference: String, Codable, CaseIterable, Sendable {
    case system, light, dark

    public var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// The accent colours STANDARD offers. A fixed palette keeps the app calm and readable: each
/// preset has a light- and a dark-mode value with at least 5:1 contrast on every background
/// of the app (`AppLayoutTests`). `StandardDesign` turns them into colours.
public enum AccentPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case champagne, sage, ocean, plum, rose, graphite

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .champagne: "Champagne"
        case .sage: "Sage"
        case .ocean: "Ocean"
        case .plum: "Plum"
        case .rose: "Rose"
        case .graphite: "Graphite"
        }
    }

    /// A few words for Claude, which cannot see the colour.
    public var summary: String {
        switch self {
        case .champagne: "warm, muted gold (the default)"
        case .sage: "soft grey-green"
        case .ocean: "calm, muted blue"
        case .plum: "dusky purple"
        case .rose: "dusty rose"
        case .graphite: "neutral dark grey, almost monochrome"
        }
    }

    /// sRGB value in light mode.
    public var lightHex: UInt32 {
        switch self {
        case .champagne: 0x6E5B37
        case .sage: 0x4C6650
        case .ocean: 0x3A5878
        case .plum: 0x6A4C70
        case .rose: 0x8A4A5E
        case .graphite: 0x4D4A46
        }
    }

    /// sRGB value in dark mode.
    public var darkHex: UInt32 {
        switch self {
        case .champagne: 0xC9AE7C
        case .sage: 0x93B39A
        case .ocean: 0x8DA9CB
        case .plum: 0xB99BC0
        case .rose: 0xD69DAE
        case .graphite: 0xB9B3AB
        }
    }

    /// "#6E5B37"
    public static func hexString(_ value: UInt32) -> String {
        let digits = String(value & 0xFFFFFF, radix: 16, uppercase: true)
        return "#" + String(repeating: "0", count: max(0, 6 - digits.count)) + digits
    }
}

/// How closely cards and lists sit together. Touch targets stay at least 44 pt either way.
public enum LayoutDensity: String, Codable, CaseIterable, Sendable {
    case comfortable, compact

    public var title: String {
        switch self {
        case .comfortable: "Comfortable"
        case .compact: "Compact"
        }
    }
}

// MARK: - Layout

/// Everything about the app's look and layout that Claude may propose to change. Each part is
/// one of the presets above, a selection of Home cards or a selection of tab-bar modules:
/// Claude cannot add colours, fonts, screens or code.
public struct AppLayout: Codable, Hashable, Sendable {
    public var mode: AppearancePreference
    public var accent: AccentPreset
    public var density: LayoutDensity
    public var home: DashboardLayout
    public var tabs: TabConfiguration

    public static let `default` = AppLayout(mode: .system, accent: .champagne, density: .comfortable, home: .default, tabs: .default)

    public init(mode: AppearancePreference, accent: AccentPreset, density: LayoutDensity, home: DashboardLayout, tabs: TabConfiguration) {
        self.mode = mode
        self.accent = accent
        self.density = density
        self.home = home
        self.tabs = tabs
    }

    /// Fields whose values differ from `other`, in display order.
    public func changedFields(comparedTo other: AppLayout) -> [AppLayoutField] {
        AppLayoutField.allCases.filter { !sameValue($0, as: other) }
    }

    public func sameValue(_ field: AppLayoutField, as other: AppLayout) -> Bool {
        switch field {
        case .mode: mode == other.mode
        case .accent: accent == other.accent
        case .density: density == other.density
        case .home: home == other.home
        case .tabs: tabs == other.tabs
        }
    }

    /// Copies one field from `other`.
    public mutating func take(_ field: AppLayoutField, from other: AppLayout) {
        switch field {
        case .mode: mode = other.mode
        case .accent: accent = other.accent
        case .density: density = other.density
        case .home: home = other.home
        case .tabs: tabs = other.tabs
        }
    }
}

/// One part of the layout, for change lists and undo.
public enum AppLayoutField: String, CaseIterable, Sendable {
    case mode, accent, density, home, tabs

    public var title: String {
        switch self {
        case .mode: "Appearance"
        case .accent: "Accent colour"
        case .density: "Spacing"
        case .home: "Home cards"
        case .tabs: "Tab bar"
        }
    }
}

/// Modules that can sit in the tab bar between Home and More.
public enum TabBarModules {
    public static var all: [AppModule] { AppModule.allCases.filter { $0 != .home && $0 != .settings } }
}

// MARK: - Proposed change

/// A change to the look and layout that Claude proposes with `update_app_layout`. Only the
/// parts that are set change; the user approves the change before it applies.
public struct AppLayoutPatch: Equatable, Sendable {
    public var mode: AppearancePreference?
    public var accent: AccentPreset?
    public var density: LayoutDensity?
    /// Cards Home shows, in this order. Every other card is hidden.
    public var homeSections: [DashboardSection]?
    /// The modules in the tab bar between Home and More, in order.
    public var tabs: [AppModule]?

    public init(mode: AppearancePreference? = nil, accent: AccentPreset? = nil, density: LayoutDensity? = nil,
                homeSections: [DashboardSection]? = nil, tabs: [AppModule]? = nil) {
        self.mode = mode
        self.accent = accent
        self.density = density
        self.homeSections = homeSections
        self.tabs = tabs
    }

    /// Reads `update_app_layout` arguments. A value outside the presets is refused, never approximated.
    public init(arguments: [String: JSONValue]) throws {
        func one<T: RawRepresentable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
            guard let raw = arguments[key], !raw.isNull else { return nil }
            guard let text = raw.stringValue, let value = T(rawValue: text) else {
                throw ToolWriteError("\(key) must be one of the options get_app_layout lists.")
            }
            return value
        }
        func list<T: RawRepresentable>(_ key: String, _ type: T.Type) throws -> [T]? where T.RawValue == String {
            guard let raw = arguments[key], !raw.isNull else { return nil }
            guard let items = raw.arrayValue else { throw ToolWriteError("\(key) must be a list.") }
            return try items.map { item in
                guard let text = item.stringValue, let value = T(rawValue: text) else {
                    throw ToolWriteError("\(key) may only contain the options get_app_layout lists.")
                }
                return value
            }
        }
        self.init(mode: try one("mode", AppearancePreference.self), accent: try one("accent", AccentPreset.self),
                  density: try one("density", LayoutDensity.self), homeSections: try list("homeSections", DashboardSection.self),
                  tabs: try list("tabs", AppModule.self))
        try validate()
    }

    public var isEmpty: Bool { mode == nil && accent == nil && density == nil && homeSections == nil && tabs == nil }

    /// The parts this change sets, in display order.
    public var fields: [AppLayoutField] {
        var result: [AppLayoutField] = []
        if mode != nil { result.append(.mode) }
        if accent != nil { result.append(.accent) }
        if density != nil { result.append(.density) }
        if homeSections != nil { result.append(.home) }
        if tabs != nil { result.append(.tabs) }
        return result
    }

    /// Checks the schema cannot express (mirrored by `checkSemantics` in backend/src/mcp/writes.ts).
    public func validate() throws {
        if isEmpty { throw ToolWriteError("Set at least one of mode, accent, density, homeSections or tabs.") }
        if let homeSections {
            if homeSections.isEmpty { throw ToolWriteError("homeSections must list at least one card.") }
            if Set(homeSections).count != homeSections.count { throw ToolWriteError("homeSections lists a card more than once.") }
        }
        if let tabs {
            if tabs.count != TabConfiguration.slotCount {
                throw ToolWriteError("tabs must list exactly \(TabConfiguration.slotCount) modules.")
            }
            if Set(tabs).count != tabs.count { throw ToolWriteError("tabs lists a module more than once.") }
            if tabs.contains(.home) || tabs.contains(.settings) {
                throw ToolWriteError("Home and Settings always keep their place; tabs takes three other modules.")
            }
        }
    }

    /// The layout after this change.
    public func applied(to layout: AppLayout) throws -> AppLayout {
        try validate()
        var result = layout
        if let mode { result.mode = mode }
        if let accent { result.accent = accent }
        if let density { result.density = density }
        if let homeSections, homeSections != layout.home.visibleSections {
            let rest = layout.home.order.filter { !homeSections.contains($0) }
            result.home = DashboardLayout(order: homeSections + rest, hidden: Set(rest), sizes: layout.home.sizes)
        }
        if let tabs { result.tabs = TabConfiguration(primary: tabs) }
        return result
    }

    /// "Change accent colour and tab bar"
    public var summary: String {
        let names = fields.map { $0 == .home ? $0.title : $0.title.lowercased() }
        return "Change " + AppLayoutChanges.list(names)
    }
}

// MARK: - Describing changes

public enum AppLayoutChanges {
    /// One line per changed part, for approval cards and the history ("Accent colour: Champagne → Sage").
    public static func describe(from old: AppLayout, to new: AppLayout) -> [String] {
        var lines: [String] = []
        if old.mode != new.mode { lines.append("Appearance: \(old.mode.title) → \(new.mode.title)") }
        if old.accent != new.accent { lines.append("Accent colour: \(old.accent.title) → \(new.accent.title)") }
        if old.density != new.density { lines.append("Spacing: \(old.density.title) → \(new.density.title)") }
        let before = old.home.visibleSections, after = new.home.visibleSections
        if before != after {
            let added = after.filter { !before.contains($0) }
            let removed = before.filter { !after.contains($0) }
            if !added.isEmpty { lines.append("Home shows " + list(added.map(\.title))) }
            if !removed.isEmpty { lines.append("Home hides " + list(removed.map(\.title))) }
            if !added.isEmpty || before.filter(after.contains) != after.filter(before.contains) {
                lines.append("Home order: " + after.map(\.title).joined(separator: ", "))
            }
        }
        if old.tabs != new.tabs {
            lines.append("Tab bar: " + old.tabs.primary.map(\.title).joined(separator: ", ")
                         + " → " + new.tabs.primary.map(\.title).joined(separator: ", "))
        }
        return lines
    }

    /// "a", "a and b", "a, b and c"
    public static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        default: items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
        }
    }
}

// MARK: - History

/// One approved change to the look and layout, kept so it can be undone.
public struct AppLayoutRevision: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var date: Date
    public var summary: String
    /// The Claude app that proposed it, e.g. "Claude".
    public var requestedBy: String
    public var before: AppLayout
    public var after: AppLayout
    /// When the user undid it.
    public var undoneAt: Date?

    public init(id: UUID = UUID(), date: Date, summary: String, requestedBy: String, before: AppLayout, after: AppLayout,
                undoneAt: Date? = nil) {
        self.id = id
        self.date = date
        self.summary = summary
        self.requestedBy = requestedBy
        self.before = before
        self.after = after
        self.undoneAt = undoneAt
    }

    public var changedFields: [AppLayoutField] { after.changedFields(comparedTo: before) }
    public var changes: [String] { AppLayoutChanges.describe(from: before, to: after) }
}

/// The changes Claude made to the look and layout with the user's approval, oldest first.
/// Undo works field by field: a part the user (or a later change) has changed since keeps
/// its current value.
public struct AppLayoutHistory: Codable, Hashable, Sendable {
    public static let limit = 20

    public private(set) var revisions: [AppLayoutRevision]

    public init(revisions: [AppLayoutRevision] = []) {
        self.revisions = Array(revisions.suffix(Self.limit))
    }

    public var isEmpty: Bool { revisions.isEmpty }

    /// Records an approved change; a change that changes nothing is not recorded.
    @discardableResult
    public mutating func record(before: AppLayout, after: AppLayout, summary: String, requestedBy: String, date: Date,
                                id: UUID = UUID()) -> AppLayoutRevision? {
        guard before != after else { return nil }
        let revision = AppLayoutRevision(id: id, date: date, summary: summary, requestedBy: requestedBy, before: before, after: after)
        revisions.append(revision)
        if revisions.count > Self.limit { revisions.removeFirst(revisions.count - Self.limit) }
        return revision
    }

    public func revision(_ id: UUID) -> AppLayoutRevision? { revisions.first { $0.id == id } }

    /// The parts undo would restore: those the change set that still have the value it set.
    public func restorableFields(of id: UUID, current: AppLayout) -> [AppLayoutField] {
        guard let revision = revision(id), revision.undoneAt == nil else { return [] }
        return revision.changedFields.filter { current.sameValue($0, as: revision.after) }
    }

    public func canUndo(_ id: UUID, current: AppLayout) -> Bool { !restorableFields(of: id, current: current).isEmpty }

    /// Restores what a change replaced, part by part, and marks it undone.
    public mutating func undo(_ id: UUID, current: AppLayout, at date: Date) throws -> (layout: AppLayout, restored: [AppLayoutField]) {
        guard let index = revisions.firstIndex(where: { $0.id == id }) else { throw ToolWriteError("This change is no longer in the history.") }
        guard revisions[index].undoneAt == nil else { throw ToolWriteError("This change has already been undone.") }
        let fields = restorableFields(of: id, current: current)
        guard !fields.isEmpty else { throw ToolWriteError("Everything this change set has been changed again since.") }
        var layout = current
        for field in fields { layout.take(field, from: revisions[index].before) }
        revisions[index].undoneAt = date
        return (layout, fields)
    }

    // Tolerant decoding: a change this version cannot read (written by a newer version on
    // another device) is skipped instead of losing the whole history.
    private enum CodingKeys: String, CodingKey { case revisions }

    private struct Skippable: Decodable {
        let revision: AppLayoutRevision?
        init(from decoder: Decoder) throws { revision = try? AppLayoutRevision(from: decoder) }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let items = try container.decodeIfPresent([Skippable].self, forKey: .revisions) ?? []
        self.init(revisions: items.compactMap(\.revision))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(revisions, forKey: .revisions)
    }
}

// MARK: - What Claude sees

public enum AppLayoutOptions {
    /// The presets `update_app_layout` accepts, with names Claude can show the user.
    public static var json: JSONValue {
        func named(_ id: String, _ name: String) -> JSONValue { ["id": .string(id), "name": .string(name)] }
        return [
            "modes": .array(AppearancePreference.allCases.map { named($0.rawValue, $0.title) }),
            "accents": .array(AccentPreset.allCases.map {
                ["id": .string($0.rawValue), "name": .string($0.title), "description": .string($0.summary),
                 "light": .string(AccentPreset.hexString($0.lightHex)), "dark": .string(AccentPreset.hexString($0.darkHex))]
            }),
            "densities": .array(LayoutDensity.allCases.map { named($0.rawValue, $0.title) }),
            "homeSections": .array(DashboardSection.allCases.map { named($0.rawValue, $0.title) }),
            "tabModules": .array(TabBarModules.all.map { named($0.rawValue, $0.title) }),
        ]
    }
}
