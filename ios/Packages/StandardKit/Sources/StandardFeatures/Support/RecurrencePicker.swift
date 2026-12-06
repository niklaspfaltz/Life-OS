import SwiftUI
import StandardCore

/// Common repeat options; a rule created elsewhere (e.g. by Claude) is kept as "Custom".
struct RecurrencePicker: View {
    @Binding var rule: RecurrenceRule?

    private enum Choice: Hashable {
        case never, daily, weekdays, weekly, monthly, yearly, custom
    }

    private var choice: Choice {
        guard let rule else { return .never }
        if rule == .daily { return .daily }
        if rule == .weekdaysOnly { return .weekdays }
        if rule == .weekly { return .weekly }
        if rule == .monthly { return .monthly }
        if rule == .yearly { return .yearly }
        return .custom
    }

    var body: some View {
        Picker("Repeat", selection: Binding(get: { choice }, set: { set($0) })) {
            Text("Never").tag(Choice.never)
            Text("Every day").tag(Choice.daily)
            Text("Weekdays").tag(Choice.weekdays)
            Text("Every week").tag(Choice.weekly)
            Text("Every month").tag(Choice.monthly)
            Text("Every year").tag(Choice.yearly)
            if choice == .custom, let rule { Text(rule.summary).tag(Choice.custom) }
        }
    }

    private func set(_ choice: Choice) {
        switch choice {
        case .never: rule = nil
        case .daily: rule = .daily
        case .weekdays: rule = .weekdaysOnly
        case .weekly: rule = .weekly
        case .monthly: rule = .monthly
        case .yearly: rule = .yearly
        case .custom: break
        }
    }
}
