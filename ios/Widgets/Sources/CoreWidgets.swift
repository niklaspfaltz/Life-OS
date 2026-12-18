import AppIntents
import StandardCore
import StandardDesign
import StandardShared
import SwiftUI
import WidgetKit

// MARK: Shared pieces

extension View {
    @ViewBuilder func standardWidgetBackground(shortcut: DeepLink, title: String) -> some View {
        if SharedStore.shared.hasSharedContainer {
            self.containerBackground(for: .widget) { StandardColor.background }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: "arrow.up.forward.app").font(.headline)
                Text("Tap to open · Live data needs App Groups").font(.caption)
                    .foregroundStyle(StandardColor.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(shortcut.url)
            .containerBackground(for: .widget) { StandardColor.background }
        }
    }


}

struct WidgetHeader: View {
    let title: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol) }
            Text(title.uppercased())
        }
        .font(.system(size: 11, weight: .semibold))
        .tracking(0.8)
        .foregroundStyle(StandardColor.accent)
    }
}

/// Shown until the app has written its first snapshot.
struct OpenAppHint: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Life OS").font(.system(size: 13, weight: .semibold)).tracking(2)
            Text("Open the app to see your day here.")
                .font(StandardFont.footnote)
                .foregroundStyle(StandardColor.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct EventLine: View {
    let event: WidgetSnapshot.Event

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(StandardColor.category(event.colorHex))
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(timeText).font(.system(size: 11)).foregroundStyle(StandardColor.textSecondary).lineLimit(1)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var timeText: String {
        if event.isAllDay { return "All day" }
        return "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))"
    }
}

struct TaskLine: View {
    let task: WidgetSnapshot.TaskItem

    var body: some View {
        HStack(spacing: 8) {
            Button(intent: CompleteTaskIntent(taskID: task.id)) {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(task.isCompleted ? StandardColor.positive : StandardColor.mutedGrey)
            }
            .buttonStyle(.plain)
            .disabled(task.isCompleted)
            Text(task.title)
                .font(.system(size: 13))
                .strikethrough(task.isCompleted)
                .foregroundStyle(task.isCompleted ? StandardColor.textSecondary : StandardColor.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if task.isOverdue {
                Image(systemName: "exclamationmark").font(.system(size: 11, weight: .bold)).foregroundStyle(StandardColor.warning)
            }
        }
    }
}

struct ProgressRingView: View {
    let progress: Double
    var lineWidth: CGFloat = 7

    var body: some View {
        ZStack {
            Circle().stroke(StandardColor.separator, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(progress, 1)))
                .stroke(StandardColor.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int((progress * 100).rounded()))%")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
    }
}

private func greeting(_ snapshot: WidgetSnapshot, now: Date) -> String {
    let hour = Calendar.current.component(.hour, from: now)
    let part = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
    guard let name = snapshot.displayName, !name.isEmpty else { return part }
    return "\(part), \(name)"
}

private func upcomingEvents(_ snapshot: WidgetSnapshot, now: Date) -> [WidgetSnapshot.Event] {
    let endOfDay = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400)
    return snapshot.events
        .filter { $0.end > now && $0.start < endOfDay }
        .sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
}

// MARK: Today

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: StandardIdentifiers.widgetKinds.today, provider: SnapshotProvider()) { entry in
            TodayWidgetView(entry: entry)
        }
        .configurationDisplayName("Today")
        .description("Your progress, next event and tasks.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        Group {
            if entry.isEmpty {
                OpenAppHint()
            } else {
                switch family {
                case .systemSmall: small
                case .systemLarge: large
                default: medium
                }
            }
        }
        .widgetURL(DeepLink.module(.home).url)
        .standardWidgetBackground(shortcut: .module(.home), title: "Life OS")
    }

    private var snapshot: WidgetSnapshot { entry.snapshot }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: entry.date.formatted(.dateTime.weekday(.wide)))
            HStack {
                ProgressRingView(progress: snapshot.dailyProgress, lineWidth: 6).frame(width: 52, height: 52)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            Text("\(snapshot.tasksRemainingToday) tasks left").font(.system(size: 13, weight: .medium))
            if let next = snapshot.nextEvent(after: entry.date) {
                Text("\(next.start.formatted(date: .omitted, time: .shortened)) \(next.title)")
                    .font(.system(size: 11))
                    .foregroundStyle(StandardColor.textSecondary)
                    .lineLimit(1)
            }
        }
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                WidgetHeader(title: entry.date.formatted(.dateTime.weekday(.wide).day().month()))
                ProgressRingView(progress: snapshot.dailyProgress).frame(width: 64, height: 64)
                Text("\(snapshot.tasksCompletedToday) done · \(snapshot.tasksRemainingToday) left")
                    .font(.system(size: 11))
                    .foregroundStyle(StandardColor.textSecondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(upcomingEvents(snapshot, now: entry.date).prefix(2)) { EventLine(event: $0) }
                ForEach(snapshot.tasks.filter { !$0.isCompleted }.prefix(2)) { TaskLine(task: $0) }
                Spacer(minLength: 0)
            }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    WidgetHeader(title: entry.date.formatted(.dateTime.weekday(.wide).day().month()))
                    Text(greeting(snapshot, now: entry.date)).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                }
                Spacer()
                ProgressRingView(progress: snapshot.dailyProgress, lineWidth: 6).frame(width: 52, height: 52)
            }
            let events = upcomingEvents(snapshot, now: entry.date)
            if !events.isEmpty {
                WidgetHeader(title: "Schedule", symbol: "calendar")
                ForEach(events.prefix(3)) { EventLine(event: $0) }
            }
            WidgetHeader(title: "Tasks", symbol: "checklist")
            let open = snapshot.tasks.filter { !$0.isCompleted }
            if open.isEmpty {
                Text("Nothing left for today.").font(.system(size: 13)).foregroundStyle(StandardColor.textSecondary)
            } else {
                ForEach(open.prefix(events.isEmpty ? 7 : 4)) { TaskLine(task: $0) }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: Agenda

struct AgendaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: StandardIdentifiers.widgetKinds.agenda, provider: SnapshotProvider()) { entry in
            AgendaWidgetView(entry: entry)
        }
        .configurationDisplayName("Agenda")
        .description("What's next on your calendar today.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct AgendaWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let events = upcomingEvents(entry.snapshot, now: entry.date)
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(title: "Agenda", symbol: "calendar")
            if entry.isEmpty {
                OpenAppHint()
            } else if events.isEmpty {
                Text("No more events today.").font(.system(size: 13)).foregroundStyle(StandardColor.textSecondary)
            } else {
                ForEach(events.prefix(limit)) { EventLine(event: $0) }
                if events.count > limit {
                    Text("+\(events.count - limit) more").font(.system(size: 11)).foregroundStyle(StandardColor.textSecondary)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(DeepLink.module(.planner).url)
        .standardWidgetBackground(shortcut: .module(.planner), title: "Planner")
    }

    private var limit: Int {
        switch family {
        case .systemSmall: 2
        case .systemLarge: 8
        default: 3
        }
    }
}

// MARK: Tasks (interactive)

struct TasksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: StandardIdentifiers.widgetKinds.tasks, provider: SnapshotProvider()) { entry in
            TasksWidgetView(entry: entry)
        }
        .configurationDisplayName("Tasks")
        .description("Today's tasks. Tap the circle to complete one.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct TasksWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                WidgetHeader(title: "Tasks", symbol: "checklist")
                Spacer()
                Link(destination: DeepLink.newTask.url) {
                    Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(StandardColor.accent)
                }
            }
            if entry.isEmpty {
                OpenAppHint()
            } else {
                let tasks = entry.snapshot.tasks
                if tasks.isEmpty {
                    Text("Nothing due today.").font(.system(size: 13)).foregroundStyle(StandardColor.textSecondary)
                } else {
                    ForEach(tasks.prefix(limit)) { TaskLine(task: $0) }
                }
            }
            Spacer(minLength: 0)
        }
        .widgetURL(DeepLink.module(.tasks).url)
        .standardWidgetBackground(shortcut: .module(.tasks), title: "Tasks")
    }

    private var limit: Int {
        switch family {
        case .systemSmall: 3
        case .systemLarge: 9
        default: 4
        }
    }
}

// MARK: Habits (interactive)

struct HabitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: StandardIdentifiers.widgetKinds.habits, provider: SnapshotProvider()) { entry in
            HabitsWidgetView(entry: entry)
        }
        .configurationDisplayName("Habits")
        .description("Check off today's habits.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct HabitsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let habits = entry.snapshot.habits
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                WidgetHeader(title: "Habits", symbol: "repeat")
                Spacer()
                if !habits.isEmpty {
                    Text("\(habits.filter(\.isDoneToday).count)/\(habits.count)")
                        .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(StandardColor.textSecondary)
                }
            }
            if entry.isEmpty {
                OpenAppHint()
            } else if habits.isEmpty {
                Text("No habits for today.").font(.system(size: 13)).foregroundStyle(StandardColor.textSecondary)
            } else {
                let columns = family == .systemSmall ? 2 : 4
                let shown = Array(habits.prefix(columns * 2))
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(stride(from: 0, to: shown.count, by: columns)), id: \.self) { start in
                        HStack(spacing: 8) {
                            ForEach(shown[start..<min(start + columns, shown.count)]) { habit in
                                HabitButton(habit: habit)
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .widgetURL(DeepLink.module(.habits).url)
        .standardWidgetBackground(shortcut: .module(.habits), title: "Habits")
    }
}

struct HabitButton: View {
    let habit: WidgetSnapshot.Habit

    var body: some View {
        Button(intent: ToggleHabitIntent(habitID: habit.id)) {
            VStack(spacing: 3) {
                Image(systemName: habit.symbol)
                    .font(.system(size: 16))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(habit.isDoneToday ? StandardColor.category(habit.colorHex) : StandardColor.surface))
                    .foregroundStyle(habit.isDoneToday ? StandardColor.background : StandardColor.textPrimary)
                Text(habit.name).font(.system(size: 10)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }
}

// MARK: Focus (interactive)

struct FocusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: StandardIdentifiers.widgetKinds.focus, provider: SnapshotProvider()) { entry in
            FocusWidgetView(entry: entry)
        }
        .configurationDisplayName("Focus")
        .description("Start or stop a focus session.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct FocusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    private var running: FocusTimerState? {
        guard let state = entry.snapshot.focus, state.status == .running || state.status == .paused else { return nil }
        return state
    }

    var body: some View {
        Group {
            if family == .accessoryCircular { circular } else { small }
        }
        .widgetURL(DeepLink.module(.focus).url)
        .standardWidgetBackground(shortcut: .module(.focus), title: "Focus")
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let state = running, state.status == .running, let end = state.phaseEndsAt, end > entry.date {
                Text(timerInterval: entry.date...end, countsDown: true)
                    .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    .multilineTextAlignment(.center)
            } else {
                Image(systemName: "timer").font(.system(size: 20))
            }
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: "Focus", symbol: "timer")
            if let state = running {
                Text(state.phase == .focus ? (state.label ?? "Focus") : "Break")
                    .font(.system(size: 13, weight: .medium)).lineLimit(1)
                if state.status == .running, let end = state.phaseEndsAt, end > entry.date {
                    Text(timerInterval: entry.date...end, countsDown: true)
                        .font(.system(size: 30, weight: .light, design: .rounded)).monospacedDigit()
                } else {
                    Text(DurationText.clock(state.remaining(now: entry.date)))
                        .font(.system(size: 30, weight: .light, design: .rounded)).monospacedDigit()
                        .foregroundStyle(StandardColor.textSecondary)
                }
                Spacer(minLength: 0)
                Button(intent: StopFocusIntent()) {
                    Label("Stop", systemImage: "stop.fill").font(.system(size: 12, weight: .semibold))
                }
                .tint(StandardColor.warning)
            } else {
                Text("\(entry.snapshot.focusMinutesToday) min today")
                    .font(.system(size: 13)).foregroundStyle(StandardColor.textSecondary)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    ForEach([25, 50], id: \.self) { minutes in
                        Button(intent: StartFocusIntent(minutes: minutes)) {
                            Text("\(minutes)m").font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity)
                        }
                        .tint(StandardColor.accent)
                    }
                }
            }
        }
    }
}

// MARK: Daily progress

struct ProgressWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: StandardIdentifiers.widgetKinds.progress, provider: SnapshotProvider()) { entry in
            ProgressWidgetView(entry: entry)
        }
        .configurationDisplayName("Daily Progress")
        .description("Tasks and habits done today.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct ProgressWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let snapshot = entry.snapshot
        Group {
            if family == .accessoryCircular {
                Gauge(value: snapshot.dailyProgress) {
                    Image(systemName: "checkmark")
                } currentValueLabel: {
                    Text("\(Int((snapshot.dailyProgress * 100).rounded()))")
                }
                .gaugeStyle(.accessoryCircularCapacity)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    WidgetHeader(title: "Today")
                    ProgressRingView(progress: snapshot.dailyProgress).frame(width: 72, height: 72)
                        .frame(maxWidth: .infinity)
                    Spacer(minLength: 0)
                    Text("\(snapshot.tasksCompletedToday + snapshot.habits.filter(\.isDoneToday).count) of \(snapshot.tasksCompletedToday + snapshot.tasksRemainingToday + snapshot.habits.count) done")
                        .font(.system(size: 11)).foregroundStyle(StandardColor.textSecondary)
                }
            }
        }
        .widgetURL(DeepLink.module(.home).url)
        .standardWidgetBackground(shortcut: .module(.home), title: "Life OS")
    }
}
