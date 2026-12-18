import StandardCore
import StandardDesign
import StandardShared
import SwiftUI
import WidgetKit

// MARK: Sleep

struct SleepWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: StandardIdentifiers.widgetKinds.sleep, provider: SnapshotProvider()) { entry in
            SleepWidgetView(entry: entry)
        }
        .configurationDisplayName("Sleep")
        .description("Last night and your weekly average, from Apple Health.")
        .supportedFamilies([.systemSmall, .accessoryRectangular])
    }
}

struct SleepWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let sleep = entry.snapshot.sleep
        VStack(alignment: .leading, spacing: family == .accessoryRectangular ? 1 : 6) {
            if family == .accessoryRectangular {
                Label("Sleep", systemImage: "bed.double").font(.system(size: 12, weight: .semibold))
            } else {
                WidgetHeader(title: "Sleep", symbol: "bed.double")
            }
            if let last = sleep?.lastNightSeconds {
                Text(DurationText.hoursMinutes(last))
                    .font(family == .accessoryRectangular ? .system(size: 17, weight: .semibold) : .system(size: 30, weight: .light, design: .rounded))
                    .monospacedDigit()
                if let average = sleep?.weekAverageSeconds {
                    Text("Avg \(DurationText.hoursMinutes(average))")
                        .font(.system(size: 11))
                        .foregroundStyle(StandardColor.textSecondary)
                }
            } else {
                Text(entry.isEmpty ? "Open Life OS to start." : "Connect Apple Health in Life OS.")
                    .font(.system(size: 12))
                    .foregroundStyle(StandardColor.textSecondary)
            }
            if family != .accessoryRectangular { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(DeepLink.module(.health).url)
        .standardWidgetBackground(shortcut: .module(.health), title: "Health")
    }
}

// MARK: Goals

struct GoalsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: StandardIdentifiers.widgetKinds.goals, provider: SnapshotProvider()) { entry in
            GoalsWidgetView(entry: entry)
        }
        .configurationDisplayName("Goals")
        .description("Progress on your active goals.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct GoalsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let goals = entry.snapshot.goals
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(title: "Goals", symbol: "flag")
            if entry.isEmpty {
                OpenAppHint()
            } else if goals.isEmpty {
                Text("No active goals.").font(.system(size: 13)).foregroundStyle(StandardColor.textSecondary)
            } else {
                ForEach(goals.prefix(family == .systemSmall ? 2 : 3)) { goal in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(goal.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(Int((goal.progress * 100).rounded()))%")
                                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(StandardColor.textSecondary)
                        }
                        ProgressView(value: min(max(goal.progress, 0), 1)).tint(StandardColor.accent)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .widgetURL(DeepLink.module(.goals).url)
        .standardWidgetBackground(shortcut: .module(.goals), title: "Goals")
    }
}

// MARK: Journal

struct JournalWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: StandardIdentifiers.widgetKinds.journal, provider: SnapshotProvider()) { entry in
            JournalWidgetView(entry: entry)
        }
        .configurationDisplayName("Journal")
        .description("Today's prompt and your writing streak.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct JournalWidgetView: View {
    let entry: SnapshotEntry

    var body: some View {
        let journal = entry.snapshot.journal
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: "Journal", symbol: "book")
            Text(journal.hasEntryToday ? "Written today." : journal.prompt)
                .font(.system(size: 16, weight: .regular, design: .serif))
                .lineLimit(3)
            Spacer(minLength: 0)
            if journal.streakDays > 0 {
                Text("\(journal.streakDays)-day streak")
                    .font(.system(size: 11)).foregroundStyle(StandardColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(journal.hasEntryToday ? DeepLink.module(.journal).url : DeepLink.newJournalEntry.url)
        .standardWidgetBackground(shortcut: .module(.journal), title: "Journal")
    }
}

// MARK: Collector

struct CollectorWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: StandardIdentifiers.widgetKinds.collector, provider: SnapshotProvider()) { entry in
            CollectorWidgetView(entry: entry)
        }
        .configurationDisplayName("Collection")
        .description("Your collection at a glance.")
        .supportedFamilies([.systemSmall])
    }
}

struct CollectorWidgetView: View {
    let entry: SnapshotEntry

    var body: some View {
        let collector = entry.snapshot.collector
        VStack(alignment: .leading, spacing: 6) {
            WidgetHeader(title: "Collection", symbol: "square.grid.2x2")
            if let name = collector.featuredName {
                VStack(alignment: .leading, spacing: 1) {
                    if let brand = collector.featuredBrand {
                        Text(brand.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1)
                            .foregroundStyle(StandardColor.textSecondary)
                    }
                    Text(name).font(.system(size: 16, weight: .medium)).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                VStack(alignment: .leading) {
                    Text("\(collector.ownedCount)").font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("Owned").font(.system(size: 10)).foregroundStyle(StandardColor.textSecondary)
                }
                VStack(alignment: .leading) {
                    Text("\(collector.wishlistCount)").font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("Wishlist").font(.system(size: 10)).foregroundStyle(StandardColor.textSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(collector.featuredItemID.map { DeepLink.collectionItem($0).url } ?? DeepLink.module(.collector).url)
        .standardWidgetBackground(shortcut: .module(.collector), title: "Collector")
    }
}

// MARK: Insights

struct InsightsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: StandardIdentifiers.widgetKinds.insights, provider: SnapshotProvider()) { entry in
            InsightsWidgetView(entry: entry)
        }
        .configurationDisplayName("This Week")
        .description("Tasks, focus and habits this week.")
        .supportedFamilies([.systemMedium])
    }
}

struct InsightsWidgetView: View {
    let entry: SnapshotEntry

    var body: some View {
        let insights = entry.snapshot.insights
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                WidgetHeader(title: "This week", symbol: "chart.bar")
                metric("\(insights.weekTasksCompleted)", "tasks done")
                metric(DurationText.hoursMinutes(TimeInterval(insights.weekFocusMinutes * 60)), "focused")
                if let rate = insights.weekHabitRate {
                    metric("\(Int((rate * 100).rounded()))%", "habits kept")
                }
            }
            Spacer(minLength: 0)
            let maxValue = max(insights.dailyCompleted.max() ?? 0, 1)
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(insights.dailyCompleted.enumerated()), id: \.offset) { _, value in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(value > 0 ? StandardColor.accent : StandardColor.separator)
                        .frame(width: 10, height: max(4, 70 * CGFloat(value) / CGFloat(maxValue)))
                }
            }
        }
        .widgetURL(DeepLink.module(.insights).url)
        .standardWidgetBackground(shortcut: .module(.insights), title: "Insights")
    }

    private func metric(_ value: String, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(label).font(.system(size: 11)).foregroundStyle(StandardColor.textSecondary)
        }
    }
}

// MARK: Lock Screen

struct LockScreenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: StandardIdentifiers.widgetKinds.lockScreen, provider: SnapshotProvider()) { entry in
            LockScreenWidgetView(entry: entry)
        }
        .configurationDisplayName("Up Next")
        .description("Your next event and open tasks.")
        .supportedFamilies([.accessoryInline, .accessoryRectangular, .accessoryCircular])
    }
}

struct LockScreenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SnapshotEntry

    var body: some View {
        let snapshot = entry.snapshot
        let next = snapshot.nextEvent(after: entry.date)
        Group {
            switch family {
            case .accessoryInline:
                if let next {
                    Text("\(next.start.formatted(date: .omitted, time: .shortened)) \(next.title)")
                } else {
                    Text("\(snapshot.tasksRemainingToday) tasks left today")
                }
            case .accessoryCircular:
                Gauge(value: snapshot.dailyProgress) {
                    Image(systemName: "checkmark")
                } currentValueLabel: {
                    Text("\(snapshot.tasksRemainingToday)")
                }
                .gaugeStyle(.accessoryCircularCapacity)
            default:
                VStack(alignment: .leading, spacing: 1) {
                    if let next {
                        Text(next.start.formatted(date: .omitted, time: .shortened)).font(.system(size: 12, weight: .semibold))
                        Text(next.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                    } else {
                        Text("No more events").font(.system(size: 13, weight: .semibold))
                    }
                    Text("\(snapshot.tasksRemainingToday) tasks left").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .widgetURL(DeepLink.module(.planner).url)
        .standardWidgetBackground(shortcut: .module(.planner), title: "Planner")
    }
}
