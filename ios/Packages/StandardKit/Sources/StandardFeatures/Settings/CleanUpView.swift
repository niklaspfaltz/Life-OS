import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Settings → Clean up: tasks, habits and goals that look forgotten. The user marks a task done, archives a habit
/// or goal, or keeps the item out of the list for 60 days. Nothing is deleted.
struct CleanUpView: View {
    @Environment(AppModel.self) private var app
    @State private var error: String?
    @State private var authorized: Bool?

    var body: some View {
        // Read first, so the list follows changes made anywhere (another screen, Claude).
        let _ = app.store.changes.revision
        let now = Date()
        let items = app.cleanUpItems(now: now)
        let kinds = CleanUpKind.allCases.filter { kind in items.contains { $0.kind == kind } }
        List {
            if items.isEmpty {
                EmptyStateView(symbol: "checkmark.circle", title: "Nothing to clean up",
                               message: "Tasks, habits and goals that look forgotten show up here.")
                    .listRowBackground(Color.clear)
            }
            ForEach(kinds, id: \.self) { kind in
                Section {
                    ForEach(items.filter { $0.kind == kind }) { item in
                        row(item, now: now)
                    }
                } header: {
                    Text(kind.sectionTitle).sectionText()
                } footer: {
                    if kind == kinds.last {
                        Text("Nothing is deleted. Keep hides an item for 60 days. Archived habits and goals can be restored in their lists.")
                            .sectionText()
                    }
                }
            }
            Section {
                Toggle("Monthly reminder", isOn: monthlyReminder)
                    .accessibilityIdentifier("cleanup.monthly")
                if authorized == false && app.preferences.featureReminders.monthlyCleanUp {
                    Text("Notifications are turned off for Life OS. Turn them on in the Settings app → Notifications → Life OS.")
                        .font(StandardFont.footnote)
                        .foregroundStyle(StandardColor.warning)
                }
            } footer: {
                Text("On the 1st at 10:00, when something is listed.").sectionText()
            }
        }
        .listStyle(.insetGrouped)
        .standardScreen()
        .navigationTitle("Clean up")
        .errorAlert($error)
    }

    private func row(_ item: CleanUpItem, now: Date) -> some View {
        VStack(alignment: .leading, spacing: StandardSpacing.xs) {
            Text(item.title.isEmpty ? "Untitled" : item.title)
                .font(StandardFont.headline)
            Text(reason(item.reason, now: now))
                .font(StandardFont.footnote)
                .foregroundStyle(StandardColor.textSecondary)
            HStack {
                Button(item.kind == .task ? "Done" : "Archive") {
                    perform($error) { try app.resolveCleanUp(item) }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("cleanup.\(item.id).primary")
                Button("Keep") { app.keepCleanUp(item) }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("cleanup.\(item.id).keep")
            }
        }
        .padding(.vertical, StandardSpacing.xs)
    }

    private func reason(_ reason: CleanUpReason, now: Date) -> String {
        switch reason {
        case .overdue(let since): "Overdue since \(day(since, now: now))"
        case .unchanged(let since): "Not changed since \(day(since, now: now))"
        case .notDone(let since?): "Not done for \(DayMath.daysBetween(since, now, calendar: app.store.tasks.calendar)) days"
        case .notDone(nil): "Never done"
        case .noProgress(let since): "No progress since \(day(since, now: now))"
        case .deadlinePassed(let date): "Deadline was \(day(date, now: now))"
        }
    }

    /// "17 Nov", with the year when it is not this year.
    private func day(_ date: Date, now: Date) -> String {
        let calendar = app.store.tasks.calendar
        let format = Date.FormatStyle.dateTime.day().month(.abbreviated)
        let thisYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return date.formatted(thisYear ? format : format.year())
    }

    /// Turning the reminder on asks for permission to send notifications.
    private var monthlyReminder: Binding<Bool> {
        Binding(get: { app.preferences.featureReminders.monthlyCleanUp },
                set: { on in
                    app.preferences.featureReminders.monthlyCleanUp = on
                    if on { Task { authorized = await app.reminders.requestAuthorization() } }
                })
    }
}

private extension CleanUpKind {
    var sectionTitle: String {
        switch self {
        case .task: "Tasks"
        case .habit: "Habits"
        case .goal: "Goals"
        }
    }
}
