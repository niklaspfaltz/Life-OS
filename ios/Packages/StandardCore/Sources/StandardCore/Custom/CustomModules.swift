import Foundation

/// Modules the user (or their connected Claude) defines as data: a name, a symbol, typed
/// fields and how a day is summarised. No code is loaded; the app renders every module
/// with the same generic screens. Rules mirror backend/src/mcp/custom.ts.

// MARK: Definition

public enum CustomFieldType: String, Codable, CaseIterable, Sendable, Identifiable {
    case number, text, toggle, rating, date, choice

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .number: "Number"
        case .text: "Text"
        case .toggle: "Yes / No"
        case .rating: "Rating"
        case .date: "Date"
        case .choice: "Choice"
        }
    }

    /// Types a day can be summarised by (charts, the Home card, daily goals).
    public var isMeasurable: Bool { self == .number || self == .rating || self == .toggle }

    /// How a day is summarised when nothing else was chosen.
    public var defaultAggregation: CustomAggregation {
        switch self {
        case .rating: .average
        case .number, .toggle: .sum
        case .text, .date, .choice: .count
        }
    }
}

public struct CustomField: Codable, Hashable, Sendable, Identifiable {
    /// Stable key entries store values under: lowercase letters, digits and `_`, starting with a letter.
    public var id: String
    public var name: String
    public var type: CustomFieldType
    /// Number fields only, e.g. "ml".
    public var unit: String?
    /// Choice fields only: 2–20 options.
    public var choices: [String]
    public var isRequired: Bool
    /// Number fields only.
    public var minimum: Double?
    public var maximum: Double?

    public init(id: String, name: String, type: CustomFieldType, unit: String? = nil, choices: [String] = [],
                isRequired: Bool = false, minimum: Double? = nil, maximum: Double? = nil) {
        self.id = id
        self.name = name
        self.type = type
        self.unit = unit
        self.choices = choices
        self.isRequired = isRequired
        self.minimum = minimum
        self.maximum = maximum
    }

    private enum CodingKeys: String, CodingKey { case id, name, type, unit, choices, isRequired, minimum, maximum }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        type = try c.decode(CustomFieldType.self, forKey: .type)
        unit = try c.decodeIfPresent(String.self, forKey: .unit)
        choices = try c.decodeIfPresent([String].self, forKey: .choices) ?? []
        isRequired = try c.decodeIfPresent(Bool.self, forKey: .isRequired) ?? false
        minimum = try c.decodeIfPresent(Double.self, forKey: .minimum)
        maximum = try c.decodeIfPresent(Double.self, forKey: .maximum)
    }

    /// "Amount (Number, ml)"
    public var label: String {
        var parts = [type.title]
        if let unit, !unit.isEmpty { parts.append(unit) }
        return "\(name) (\(parts.joined(separator: ", ")))"
    }
}

/// How the values of a day are combined.
public enum CustomAggregation: String, Codable, CaseIterable, Sendable, Identifiable {
    case sum, average, latest, count

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sum: "Total per day"
        case .average: "Average per day"
        case .latest: "Latest value"
        case .count: "Number of entries"
        }
    }
}

public enum CustomChartStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case bar, line, none

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .bar: "Bars"
        case .line: "Line"
        case .none: "No chart"
        }
    }
}

public struct CustomModuleDefinition: Codable, Hashable, Sendable {
    public var name: String
    public var symbol: String
    public var fields: [CustomField]
    /// Removed fields. Their values stay in the entries; adding a field with the same id and type restores it.
    public var removedFields: [CustomField]
    /// The field charted and shown on Home. nil: entries are counted.
    public var primaryFieldID: String?
    public var aggregation: CustomAggregation
    public var chart: CustomChartStyle
    public var showOnHome: Bool
    /// Target for a day's summary value (e.g. 2000 ml).
    public var dailyGoal: Double?

    public init(name: String, symbol: String = CustomModuleSymbols.fallback, fields: [CustomField],
                removedFields: [CustomField] = [], primaryFieldID: String? = nil, aggregation: CustomAggregation = .count,
                chart: CustomChartStyle = .bar, showOnHome: Bool = true, dailyGoal: Double? = nil) {
        self.name = name
        self.symbol = symbol
        self.fields = fields
        self.removedFields = removedFields
        self.primaryFieldID = primaryFieldID
        self.aggregation = aggregation
        self.chart = chart
        self.showOnHome = showOnHome
        self.dailyGoal = dailyGoal
    }

    /// A definition with sensible defaults: the first measurable field is charted and
    /// summarised the way its type suggests.
    public static func make(name: String, symbol: String?, fields: [CustomField], primaryFieldID: String?? = nil,
                            aggregation: CustomAggregation? = nil, chart: CustomChartStyle? = nil, showOnHome: Bool = true,
                            dailyGoal: Double? = nil) -> CustomModuleDefinition {
        let primary: String? = primaryFieldID ?? fields.first(where: { $0.type.isMeasurable })?.id
        let primaryType = fields.first { $0.id == primary }?.type
        return CustomModuleDefinition(
            name: name, symbol: symbol ?? CustomModuleSymbols.fallback, fields: fields, primaryFieldID: primary,
            aggregation: aggregation ?? primaryType?.defaultAggregation ?? .count,
            chart: chart ?? .bar, showOnHome: showOnHome, dailyGoal: dailyGoal)
    }

    private enum CodingKeys: String, CodingKey {
        case name, symbol, fields, removedFields, primaryFieldID, aggregation, chart, showOnHome, dailyGoal
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol) ?? CustomModuleSymbols.fallback
        fields = try c.decodeIfPresent([CustomField].self, forKey: .fields) ?? []
        removedFields = try c.decodeIfPresent([CustomField].self, forKey: .removedFields) ?? []
        primaryFieldID = try c.decodeIfPresent(String.self, forKey: .primaryFieldID)
        aggregation = (try? c.decodeIfPresent(CustomAggregation.self, forKey: .aggregation)) ?? .count
        chart = (try? c.decodeIfPresent(CustomChartStyle.self, forKey: .chart)) ?? .bar
        showOnHome = try c.decodeIfPresent(Bool.self, forKey: .showOnHome) ?? false
        dailyGoal = try c.decodeIfPresent(Double.self, forKey: .dailyGoal)
    }

    public func field(_ id: String) -> CustomField? { fields.first { $0.id == id } }

    /// The charted field, when it still exists and can be measured.
    public var primaryField: CustomField? {
        guard let primaryFieldID, let field = field(primaryFieldID), field.type.isMeasurable else { return nil }
        return field
    }

    /// The aggregation actually used: entries are counted when nothing is charted.
    public var effectiveAggregation: CustomAggregation { primaryField == nil ? .count : aggregation }

    /// Throws `ToolWriteError` with a message Claude and the user can act on.
    public func validate() throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...CustomModuleLimits.nameLength).contains(trimmedName.count) else {
            throw ToolWriteError("The module name must have 1 to \(CustomModuleLimits.nameLength) characters.")
        }
        guard CustomModuleSymbols.all.contains(symbol) else { throw ToolWriteError("Unknown symbol \(symbol).") }
        guard (1...CustomModuleLimits.fieldCount).contains(fields.count) else {
            throw ToolWriteError("A module needs 1 to \(CustomModuleLimits.fieldCount) fields.")
        }
        var ids = Set<String>()
        for field in fields {
            try CustomModuleLimits.validate(field)
            guard ids.insert(field.id).inserted else { throw ToolWriteError("The field id \(field.id) is used twice.") }
        }
        for removed in removedFields where ids.contains(removed.id) {
            throw ToolWriteError("The field id \(removed.id) is also listed as removed.")
        }
        if let primaryFieldID {
            guard let field = field(primaryFieldID) else { throw ToolWriteError("primaryFieldId \(primaryFieldID) is not a field of this module.") }
            guard field.type.isMeasurable else {
                throw ToolWriteError("The charted field must be a number, rating or yes/no field.")
            }
        }
        if let dailyGoal, !(dailyGoal > 0 && dailyGoal <= 1_000_000_000) {
            throw ToolWriteError("dailyGoal must be greater than 0.")
        }
    }

    /// Trims names and drops options that do not apply to a field's type.
    public func normalized() -> CustomModuleDefinition {
        var copy = self
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.fields = fields.map(CustomModuleLimits.normalized)
        return copy
    }
}

public enum CustomModuleLimits {
    public static let nameLength = 40
    public static let fieldCount = 12
    public static let fieldNameLength = 40
    public static let unitLength = 12
    public static let choiceCount = 2...20
    public static let choiceLength = 40
    public static let textValueLength = 1000
    public static let noteLength = 2000
    public static let ratingRange = 1...5
    public static let historyLength = 20

    /// `^[a-z][a-z0-9_]{0,31}$`
    public static func isValidFieldID(_ id: String) -> Bool {
        guard let first = id.unicodeScalars.first, (1...32).contains(id.unicodeScalars.count), ("a"..."z").contains(first) else { return false }
        return id.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
    }

    public static func validate(_ field: CustomField) throws {
        guard isValidFieldID(field.id) else {
            throw ToolWriteError("Field id \(field.id) must start with a letter and use only a–z, 0–9 and _ (at most 32).")
        }
        let name = field.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...fieldNameLength).contains(name.count) else {
            throw ToolWriteError("The name of field \(field.id) must have 1 to \(fieldNameLength) characters.")
        }
        if let unit = field.unit, unit.count > unitLength {
            throw ToolWriteError("The unit of field \(field.id) may have at most \(unitLength) characters.")
        }
        if field.type == .choice {
            guard choiceCount.contains(field.choices.count) else {
                throw ToolWriteError("Choice field \(field.id) needs \(choiceCount.lowerBound) to \(choiceCount.upperBound) options.")
            }
            var seen = Set<String>()
            for choice in field.choices {
                let trimmed = choice.trimmingCharacters(in: .whitespacesAndNewlines)
                guard (1...choiceLength).contains(trimmed.count) else {
                    throw ToolWriteError("Options of field \(field.id) must have 1 to \(choiceLength) characters.")
                }
                guard seen.insert(trimmed.lowercased()).inserted else {
                    throw ToolWriteError("Field \(field.id) lists the option \(trimmed) twice.")
                }
            }
        }
        if field.type == .number, let minimum = field.minimum, let maximum = field.maximum, minimum > maximum {
            throw ToolWriteError("The minimum of field \(field.id) is above its maximum.")
        }
    }

    static func normalized(_ field: CustomField) -> CustomField {
        var copy = field
        copy.name = field.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let unit = field.unit?.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.unit = field.type == .number && unit?.isEmpty == false ? unit : nil
        copy.choices = field.type == .choice ? field.choices.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } : []
        if field.type != .number {
            copy.minimum = nil
            copy.maximum = nil
        }
        return copy
    }

    /// A field id derived from a name ("Glasses of water" → "glasses_of_water"), unique among `taken`.
    public static func fieldID(for name: String, taken: Set<String>) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        var slug = ""
        var lastWasSeparator = false
        for scalar in folded.unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                slug.unicodeScalars.append(scalar)
                lastWasSeparator = false
            } else if !slug.isEmpty, !lastWasSeparator {
                slug.append("_")
                lastWasSeparator = true
            }
        }
        while slug.hasSuffix("_") { slug.removeLast() }
        if slug.isEmpty || !("a"..."z").contains(slug.unicodeScalars.first!) { slug = "field" + (slug.isEmpty ? "" : "_" + slug) }
        slug = String(slug.prefix(28))
        while slug.hasSuffix("_") { slug.removeLast() }
        var candidate = slug
        var counter = 2
        while taken.contains(candidate) {
            candidate = "\(slug)_\(counter)"
            counter += 1
        }
        return candidate
    }
}

/// SF Symbols a module may use. Shared with the tool catalog (`create_custom_module.symbol`).
public enum CustomModuleSymbols {
    public static let fallback = "square.grid.2x2.fill"

    public static let all: [String] = [
        "square.grid.2x2.fill", "drop.fill", "cup.and.saucer.fill", "wineglass.fill", "fork.knife", "carrot.fill",
        "figure.walk", "figure.run", "dumbbell.fill", "bicycle", "bed.double.fill", "heart.fill", "pills.fill",
        "brain.head.profile", "face.smiling", "leaf.fill", "sun.max.fill", "moon.fill", "bolt.fill", "flame.fill",
        "scalemass.fill", "book.fill", "graduationcap.fill", "pencil", "paintbrush.fill", "music.note",
        "gamecontroller.fill", "camera.fill", "airplane", "car.fill", "house.fill", "briefcase.fill", "cart.fill",
        "creditcard.fill", "dollarsign.circle.fill", "pawprint.fill", "phone.fill", "tv.fill", "clock.fill",
        "star.fill", "checkmark.circle.fill", "chart.bar.fill", "sparkles",
    ]
}

// MARK: Entries

public struct CustomEntrySnapshot: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var moduleID: UUID
    public var date: Date
    /// Field id → value (number, string or bool).
    public var values: [String: JSONValue]
    public var note: String
    public var updatedAt: Date

    public init(id: UUID = UUID(), moduleID: UUID, date: Date, values: [String: JSONValue], note: String = "", updatedAt: Date = Date()) {
        self.id = id
        self.moduleID = moduleID
        self.date = date
        self.values = values
        self.note = note
        self.updatedAt = updatedAt
    }
}

public enum CustomEntryValidator {
    /// Validates `input` against the module's fields and returns the values to store.
    /// - Parameter existing: the stored values when an entry is edited; `input` is merged
    ///   into them and an explicit null removes a value. Values of removed fields are kept.
    public static func validate(_ input: [String: JSONValue], definition: CustomModuleDefinition,
                                existing: [String: JSONValue]? = nil, note: String) throws -> [String: JSONValue] {
        var result = existing ?? [:]
        for key in input.keys.sorted() {
            let value = input[key]!
            guard let field = definition.field(key) else {
                let known = definition.fields.map(\.id).joined(separator: ", ")
                throw ToolWriteError("Unknown field \(key). The fields of this module are: \(known).")
            }
            if value.isNull {
                result.removeValue(forKey: key)
                continue
            }
            if let normalized = try normalize(value, for: field) {
                result[key] = normalized
            } else {
                result.removeValue(forKey: key)
            }
        }
        for field in definition.fields where field.isRequired && result[field.id] == nil {
            throw ToolWriteError("\(field.name) (\(field.id)) is required.")
        }
        let hasValue = definition.fields.contains { result[$0.id] != nil }
        if !hasValue && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ToolWriteError("An entry needs at least one value or a note.")
        }
        if note.count > CustomModuleLimits.noteLength {
            throw ToolWriteError("The note may have at most \(CustomModuleLimits.noteLength) characters.")
        }
        return result
    }

    /// nil: the value is empty (blank text) and is not stored.
    static func normalize(_ value: JSONValue, for field: CustomField) throws -> JSONValue? {
        switch field.type {
        case .number:
            guard let number = value.doubleValue, number.isFinite else { throw ToolWriteError("\(field.id) must be a number.") }
            if let minimum = field.minimum, number < minimum { throw ToolWriteError("\(field.id) must be at least \(CustomFormat.number(minimum)).") }
            if let maximum = field.maximum, number > maximum { throw ToolWriteError("\(field.id) must be at most \(CustomFormat.number(maximum)).") }
            return .number(number)
        case .text:
            guard let text = value.stringValue else { throw ToolWriteError("\(field.id) must be text.") }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return nil }
            guard trimmed.count <= CustomModuleLimits.textValueLength else {
                throw ToolWriteError("\(field.id) may have at most \(CustomModuleLimits.textValueLength) characters.")
            }
            return .string(trimmed)
        case .toggle:
            guard let flag = value.boolValue else { throw ToolWriteError("\(field.id) must be true or false.") }
            return .bool(flag)
        case .rating:
            guard let rating = value.intValue, CustomModuleLimits.ratingRange.contains(rating) else {
                throw ToolWriteError("\(field.id) must be a whole number from 1 to 5.")
            }
            return .number(Double(rating))
        case .date:
            guard let text = value.stringValue, isDayKey(text) else { throw ToolWriteError("\(field.id) must be a date like 2026-03-01.") }
            return .string(text)
        case .choice:
            let wanted = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard let wanted, let match = field.choices.first(where: { $0.lowercased() == wanted }) else {
                throw ToolWriteError("\(field.id) must be one of: \(field.choices.joined(separator: ", ")).")
            }
            return .string(match)
        }
    }

    static func isDayKey(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard text.count == 10, parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), day >= 1 else { return false }
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return day <= lengths[month - 1]
    }
}

// MARK: Statistics

public struct CustomDayValue: Equatable, Sendable {
    public var day: String
    /// nil when the charted field has no value on this day.
    public var value: Double?
    public var entryCount: Int

    public init(day: String, value: Double?, entryCount: Int) {
        self.day = day
        self.value = value
        self.entryCount = entryCount
    }
}

public enum CustomModuleStats {
    /// A day's value. Entries must be ordered by time (oldest first). Matches the server's
    /// `dayValue`: values are rounded to two decimals.
    public static func dayValue(_ values: [[String: JSONValue]], definition: CustomModuleDefinition) -> Double? {
        guard let field = definition.primaryField else { return Double(values.count) }
        let numbers: [Double] = values.compactMap { entry in
            guard let value = entry[field.id] else { return nil }
            if let flag = value.boolValue { return flag ? 1 : 0 }
            return value.doubleValue
        }
        guard !numbers.isEmpty else { return nil }
        switch definition.aggregation {
        case .sum: return round2(numbers.reduce(0, +))
        case .average: return round2(numbers.reduce(0, +) / Double(numbers.count))
        case .latest: return round2(numbers.last!)
        case .count: return Double(numbers.count)
        }
    }

    /// Days with entries, oldest first.
    public static func daily(_ entries: [CustomEntrySnapshot], definition: CustomModuleDefinition, calendar: Calendar) -> [CustomDayValue] {
        let grouped = Dictionary(grouping: entries) { DayMath.dayKey($0.date, calendar: calendar) }
        return grouped.keys.sorted().map { day in
            let sorted = grouped[day]!.sorted(by: chronological)
            return CustomDayValue(day: day, value: dayValue(sorted.map(\.values), definition: definition), entryCount: sorted.count)
        }
    }

    /// One value per day for the last `days` days ending today (nil: no value). For charts.
    public static func series(_ entries: [CustomEntrySnapshot], definition: CustomModuleDefinition, days: Int,
                              now: Date, calendar: Calendar) -> [(day: Date, value: Double?)] {
        let byDay = Dictionary(daily(entries, definition: definition, calendar: calendar).map { ($0.day, $0.value) },
                               uniquingKeysWith: { first, _ in first })
        return (0..<max(1, days)).reversed().map { offset in
            let day = DayMath.startOfDay(DayMath.addDays(-offset, to: now, calendar: calendar), calendar: calendar)
            return (day, byDay[DayMath.dayKey(day, calendar: calendar)] ?? nil)
        }
    }

    /// The value of today (nil: nothing recorded).
    public static func today(_ entries: [CustomEntrySnapshot], definition: CustomModuleDefinition, now: Date, calendar: Calendar) -> Double? {
        let key = DayMath.dayKey(now, calendar: calendar)
        let todays = entries.filter { DayMath.dayKey($0.date, calendar: calendar) == key }.sorted(by: chronological)
        guard !todays.isEmpty else { return nil }
        return dayValue(todays.map(\.values), definition: definition)
    }

    /// "1.5 L today · goal 2 L", "3 entries today", "Nothing recorded today".
    public static func todaySummary(_ entries: [CustomEntrySnapshot], definition: CustomModuleDefinition, now: Date, calendar: Calendar) -> String {
        let value = today(entries, definition: definition, now: now, calendar: calendar)
        var text: String
        if let value {
            text = CustomFormat.dayValue(value, definition: definition) + " today"
        } else {
            text = "Nothing recorded today"
        }
        if let goal = definition.dailyGoal {
            text += " · goal \(CustomFormat.dayValue(goal, definition: definition))"
        }
        return text
    }

    /// Progress towards the daily goal (0…1), nil without a goal.
    public static func goalProgress(today value: Double?, definition: CustomModuleDefinition) -> Double? {
        guard let goal = definition.dailyGoal, goal > 0 else { return nil }
        return min(max((value ?? 0) / goal, 0), 1)
    }

    static func chronological(_ a: CustomEntrySnapshot, _ b: CustomEntrySnapshot) -> Bool {
        a.date != b.date ? a.date < b.date : a.id.uuidString < b.id.uuidString
    }

    /// Same rounding as `Math.round(v * 100) / 100` on the server.
    public static func round2(_ value: Double) -> Double {
        (value * 100 + 0.5).rounded(.down) / 100
    }
}

public enum CustomFormat {
    /// "2", "1.5", "0.25"
    public static func number(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < 1e15 { return String(Int(value)) }
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// A day's value with the unit of the charted field, or "3 entries".
    public static func dayValue(_ value: Double, definition: CustomModuleDefinition) -> String {
        guard let field = definition.primaryField, definition.aggregation != .count else {
            let count = Int(value)
            return count == 1 ? "1 entry" : "\(number(value)) entries"
        }
        switch field.type {
        case .rating: return "\(number(value)) / 5"
        case .toggle:
            if definition.aggregation == .average { return "\(Int((value * 100).rounded())) %" }
            return definition.aggregation == .latest ? (value >= 1 ? "Yes" : "No") : "\(number(value))× yes"
        default:
            if let unit = field.unit, !unit.isEmpty { return "\(number(value)) \(unit)" }
            return number(value)
        }
    }

    /// Reads a number typed by the user: "1,5", "1.5", "1 250", "1.250,5" and "1,250.5" all work.
    public static func parseNumber(_ text: String) -> Double? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: "\u{202F}", with: "").replacingOccurrences(of: "'", with: "")
        guard !cleaned.isEmpty else { return nil }
        let lastComma = cleaned.lastIndex(of: ","), lastDot = cleaned.lastIndex(of: ".")
        if let lastComma, let lastDot {
            // The separator that comes last is the decimal one; the other groups thousands.
            if lastComma > lastDot {
                cleaned = cleaned.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            } else {
                cleaned = cleaned.replacingOccurrences(of: ",", with: "")
            }
        } else if lastComma != nil {
            let commas = cleaned.filter { $0 == "," }.count
            let afterLast = cleaned.distance(from: cleaned.index(after: lastComma!), to: cleaned.endIndex)
            // "1,250,000" groups thousands; "1,5" and "1,250" (one comma) are decimals.
            cleaned = commas > 1 && afterLast == 3 ? cleaned.replacingOccurrences(of: ",", with: "")
                : cleaned.replacingOccurrences(of: ",", with: ".")
        } else if lastDot != nil, cleaned.filter({ $0 == "." }).count > 1 {
            cleaned = cleaned.replacingOccurrences(of: ".", with: "")
        }
        guard let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    /// A number for a text field, with the user's decimal separator.
    public static func editingText(_ value: Double, decimalSeparator: String = Locale.current.decimalSeparator ?? ".") -> String {
        number(value).replacingOccurrences(of: ".", with: decimalSeparator)
    }

    /// One stored value, for lists.
    public static func value(_ value: JSONValue, field: CustomField) -> String {
        switch field.type {
        case .number:
            let text = value.doubleValue.map(number) ?? "–"
            if let unit = field.unit, !unit.isEmpty { return "\(text) \(unit)" }
            return text
        case .rating: return value.intValue.map { String(repeating: "★", count: $0) + String(repeating: "☆", count: max(0, 5 - $0)) } ?? "–"
        case .toggle: return value.boolValue == true ? "Yes" : "No"
        case .text, .date, .choice: return value.stringValue ?? "–"
        }
    }
}

// MARK: Changes and history

public struct CustomFieldUpdate: Equatable, Sendable {
    public var id: String
    public var name: String?
    /// Outer nil: unchanged; inner nil: removed.
    public var unit: String??
    public var choices: [String]?
    public var isRequired: Bool?
    public var minimum: Double??
    public var maximum: Double??

    public init(id: String, name: String? = nil, unit: String?? = nil, choices: [String]? = nil, isRequired: Bool? = nil,
                minimum: Double?? = nil, maximum: Double?? = nil) {
        self.id = id
        self.name = name
        self.unit = unit
        self.choices = choices
        self.isRequired = isRequired
        self.minimum = minimum
        self.maximum = maximum
    }
}

/// A change to a module's definition (`update_custom_module`). Field types never change:
/// a field is removed (its values are kept) and a new one added instead.
public struct CustomModulePatch: Equatable, Sendable {
    public var name: String?
    public var symbol: String?
    public var addFields: [CustomField]
    public var updateFields: [CustomFieldUpdate]
    public var removeFieldIDs: [String]
    public var primaryFieldID: String??
    public var aggregation: CustomAggregation?
    public var chart: CustomChartStyle?
    public var showOnHome: Bool?
    public var dailyGoal: Double??

    public init(name: String? = nil, symbol: String? = nil, addFields: [CustomField] = [], updateFields: [CustomFieldUpdate] = [],
                removeFieldIDs: [String] = [], primaryFieldID: String?? = nil, aggregation: CustomAggregation? = nil,
                chart: CustomChartStyle? = nil, showOnHome: Bool? = nil, dailyGoal: Double?? = nil) {
        self.name = name
        self.symbol = symbol
        self.addFields = addFields
        self.updateFields = updateFields
        self.removeFieldIDs = removeFieldIDs
        self.primaryFieldID = primaryFieldID
        self.aggregation = aggregation
        self.chart = chart
        self.showOnHome = showOnHome
        self.dailyGoal = dailyGoal
    }

    public var isEmpty: Bool {
        name == nil && symbol == nil && addFields.isEmpty && updateFields.isEmpty && removeFieldIDs.isEmpty
            && primaryFieldID == nil && aggregation == nil && chart == nil && showOnHome == nil && dailyGoal == nil
    }

    public func applied(to definition: CustomModuleDefinition) throws -> CustomModuleDefinition {
        guard !isEmpty else { throw ToolWriteError("The change is empty.") }
        var next = definition
        if let name { next.name = name }
        if let symbol { next.symbol = symbol }
        for id in removeFieldIDs {
            guard let index = next.fields.firstIndex(where: { $0.id == id }) else {
                throw ToolWriteError("removeFieldIds: \(id) is not a field of this module.")
            }
            let removed = next.fields.remove(at: index)
            next.removedFields.removeAll { $0.id == id }
            next.removedFields.append(removed)
            if next.primaryFieldID == id { next.primaryFieldID = nil }
        }
        for update in updateFields {
            guard let index = next.fields.firstIndex(where: { $0.id == update.id }) else {
                throw ToolWriteError("updateFields: \(update.id) is not a field of this module.")
            }
            var field = next.fields[index]
            if let name = update.name { field.name = name }
            if let unit = update.unit { field.unit = unit }
            if let choices = update.choices { field.choices = choices }
            if let isRequired = update.isRequired { field.isRequired = isRequired }
            if let minimum = update.minimum { field.minimum = minimum }
            if let maximum = update.maximum { field.maximum = maximum }
            next.fields[index] = field
        }
        for field in addFields {
            if next.fields.contains(where: { $0.id == field.id }) {
                throw ToolWriteError("addFields: a field with id \(field.id) already exists.")
            }
            if let removed = next.removedFields.first(where: { $0.id == field.id }) {
                guard removed.type == field.type else {
                    throw ToolWriteError("addFields: the id \(field.id) belonged to a removed \(removed.type.title.lowercased()) field. Choose another id.")
                }
                next.removedFields.removeAll { $0.id == field.id }
            }
            next.fields.append(field)
        }
        if let primaryFieldID { next.primaryFieldID = primaryFieldID }
        if let aggregation { next.aggregation = aggregation }
        if let chart { next.chart = chart }
        if let showOnHome { next.showOnHome = showOnHome }
        if let dailyGoal { next.dailyGoal = dailyGoal }
        next = next.normalized()
        try next.validate()
        return next
    }
}

public enum CustomModuleChanges {
    /// Human-readable lines for approval cards and the change history.
    public static func describe(from old: CustomModuleDefinition?, to new: CustomModuleDefinition) -> [String] {
        guard let old else {
            var lines = ["New module “\(new.name)” with " + new.fields.map(\.label).joined(separator: ", ")]
            if new.showOnHome { lines.append("Shown on Home") }
            if let goal = new.dailyGoal { lines.append("Daily goal \(CustomFormat.dayValue(goal, definition: new))") }
            return lines
        }
        var lines: [String] = []
        if old.name != new.name { lines.append("Rename to “\(new.name)”") }
        if old.symbol != new.symbol { lines.append("New symbol") }
        let oldIDs = Set(old.fields.map(\.id)), newIDs = Set(new.fields.map(\.id))
        for field in new.fields where !oldIDs.contains(field.id) {
            lines.append(old.removedFields.contains { $0.id == field.id } ? "Restore field \(field.label)" : "Add field \(field.label)")
        }
        for field in old.fields where !newIDs.contains(field.id) {
            lines.append("Remove field “\(field.name)” (its values are kept)")
        }
        for field in new.fields {
            guard let before = old.field(field.id), before != field else { continue }
            if before.name != field.name { lines.append("Rename field “\(before.name)” to “\(field.name)”") }
            if before.unit != field.unit || before.choices != field.choices || before.isRequired != field.isRequired
                || before.minimum != field.minimum || before.maximum != field.maximum {
                lines.append("Change options of “\(field.name)”")
            }
        }
        if old.primaryFieldID != new.primaryFieldID || old.aggregation != new.aggregation {
            let charted = new.primaryField.map { "“\($0.name)”, \(new.aggregation.title.lowercased())" } ?? "number of entries"
            lines.append("Summarise by \(charted)")
        }
        if old.chart != new.chart { lines.append("Chart: \(new.chart.title.lowercased())") }
        if old.showOnHome != new.showOnHome { lines.append(new.showOnHome ? "Show on Home" : "Hide from Home") }
        if old.dailyGoal != new.dailyGoal {
            lines.append(new.dailyGoal.map { "Daily goal \(CustomFormat.dayValue($0, definition: new))" } ?? "Remove the daily goal")
        }
        return lines.isEmpty ? ["No visible change"] : lines
    }
}

/// One step in a module's change history. `previous` restores the definition before the change (nil: the module was created).
public struct CustomModuleRevision: Codable, Hashable, Sendable, Identifiable {
    public enum Source: String, Codable, Sendable { case claude, user }

    public var id: UUID
    public var date: Date
    public var summary: String
    public var source: Source
    public var previous: CustomModuleDefinition?

    public init(id: UUID = UUID(), date: Date, summary: String, source: Source, previous: CustomModuleDefinition?) {
        self.id = id
        self.date = date
        self.summary = summary
        self.source = source
        self.previous = previous
    }

    /// Appends `revision`, keeping the newest `CustomModuleLimits.historyLength`.
    public static func appending(_ revision: CustomModuleRevision, to history: [CustomModuleRevision]) -> [CustomModuleRevision] {
        Array((history + [revision]).suffix(CustomModuleLimits.historyLength))
    }
}
