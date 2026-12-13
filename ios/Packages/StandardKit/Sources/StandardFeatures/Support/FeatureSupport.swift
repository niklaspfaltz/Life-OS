import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Shows a save error from any repository call made through `perform`.
struct ErrorBanner: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.alert("Something went wrong", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }
}

extension View {
    func errorAlert(_ message: Binding<String?>) -> some View { modifier(ErrorBanner(message: message)) }
}

/// Runs a throwing repository call and turns a failure into an alert message.
@MainActor
func perform(_ message: Binding<String?>, _ body: () throws -> Void) {
    do {
        try body()
    } catch {
        message.wrappedValue = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }
}

/// Comma-separated tags in a text field.
struct TagField: View {
    @Binding var tags: [String]
    @State private var text = ""

    var body: some View {
        TextField("Tags, separated by commas", text: $text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onAppear { text = tags.joined(separator: ", ") }
            .onChange(of: text) { _, value in
                tags = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
    }
}

/// A date that may be absent ("No date" toggle + picker).
struct OptionalDateRow: View {
    let title: String
    @Binding var date: Date?
    var includesTime: Bool = false
    var defaultDate: Date = Calendar.current.startOfDay(for: Date())

    var body: some View {
        Toggle(title, isOn: Binding(get: { date != nil }, set: { date = $0 ? (date ?? defaultDate) : nil }))
        if let value = date {
            DatePicker(title, selection: Binding(get: { value }, set: { date = $0 }),
                       displayedComponents: includesTime ? [.date, .hourAndMinute] : [.date])
                .labelsHidden()
        }
    }
}

/// Minutes after midnight edited as a time of day.
struct MinutesTimePicker: View {
    let title: String
    @Binding var minutes: Int

    var body: some View {
        DatePicker(title, selection: Binding(get: {
            DayMath.date(on: Calendar.current.startOfDay(for: Date()), minutesSinceMidnight: minutes, calendar: .current)
        }, set: {
            minutes = DayMath.minutesSinceMidnight($0, calendar: .current)
        }), displayedComponents: .hourAndMinute)
    }
}

enum DayText {
    /// "Today", "Tomorrow", "Yesterday" or a short date.
    static func relative(_ date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    static func due(_ date: Date, hasTime: Bool, calendar: Calendar = .current) -> String {
        hasTime ? "\(relative(date, calendar: calendar)), \(date.formatted(date: .omitted, time: .shortened))" : relative(date, calendar: calendar)
    }

    static func timeRange(_ start: Date, _ end: Date) -> String {
        "\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))"
    }
}

/// Re-renders a view when any repository saved (`ChangeCoordinator.revision`).
struct DataRevisionReader<Content: View>: View {
    @Environment(AppModel.self) private var app
    @ViewBuilder var content: () -> Content

    var body: some View {
        let _ = app.store.changes.revision
        content()
    }
}

/// The screen for a module (used by the tab bar, More and deep links).
struct ModuleScreen: View {
    let module: AppModule

    var body: some View {
        screen.tourOverlay(.module(module))
    }

    @ViewBuilder
    private var screen: some View {
        switch module {
        case .home: HomeView()
        case .planner: PlannerView()
        case .tasks: TasksView()
        case .journal: JournalView()
        case .health: HealthView()
        case .habits: HabitsView()
        case .collector: CollectorView()
        case .knowledge: KnowledgeView()
        case .goals: GoalsView()
        case .focus: FocusView()
        case .freeTime: FreeTimeView()
        case .insights: InsightsView()
        case .modules: CustomModulesView()
        case .travel: TravelView()
        case .screenTime: ScreenTimeView()
        case .settings: SettingsView()
        }
    }
}

/// Toolbar "+" button.
struct AddButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
        }
        .accessibilityLabel(label)
    }
}
