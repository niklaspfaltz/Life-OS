import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// Day planner: week strip, all-day events and a timeline of appointments (STANDARD and Apple
/// Calendar) and time blocks, plus "Plan my day".
struct PlannerView: View {
    @Environment(AppModel.self) private var app
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var appleEvents: [AgendaEvent] = []
    /// The selected day's entries the user said don't concern them.
    @State private var dismissed: [AgendaEvent] = []
    @State private var reminders: [AppleReminder] = []
    @State private var editor: EventEditorTarget?
    @State private var editingBlock: TimeBlock?
    @State private var newBlock = false
    @State private var planning = false
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        let calendar = app.store.planner.calendar
        let interval = DayMath.dayInterval(containing: day, calendar: calendar)
        let events = CalendarGrid.deduplicate(app.store.planner.occurrences(in: interval) + appleEvents.filter { $0.interval.intersects(interval) })
        let allDay = events.filter(\.isAllDay)
        let timed = events.filter { !$0.isAllDay }
        let blocks = app.store.planner.plan(for: day)?.sortedBlocks ?? []
        VStack(spacing: 0) {
            // Top padding keeps the weekday letters clear of the toolbar buttons' glass shadow.
            WeekStrip(selected: $day, calendar: calendar)
                .padding(.horizontal, StandardSpacing.screenMargin)
                .padding(.top, StandardSpacing.xs)
                .padding(.bottom, StandardSpacing.xs)
            Divider()
            if !allDay.isEmpty {
                VStack(alignment: .leading, spacing: StandardSpacing.xxs) {
                    ForEach(allDay) { event in
                        Button { editor = .existing(event) } label: { AgendaRow(event: event) }.buttonStyle(.plain)
                            .eventRelevanceMenu(event)
                    }
                }
                .padding(.horizontal, StandardSpacing.screenMargin)
                .padding(.vertical, StandardSpacing.xs)
                Divider()
            }
            if !dismissed.isEmpty {
                DismissedEventsStrip(events: dismissed.filter { $0.interval.intersects(interval) })
                    .padding(.horizontal, StandardSpacing.screenMargin)
                    .padding(.vertical, StandardSpacing.xs)
                Divider()
            }
            if !reminders.isEmpty {
                AppleRemindersStrip(reminders: reminders, calendar: calendar)
                    .padding(.horizontal, StandardSpacing.screenMargin)
                    .padding(.vertical, StandardSpacing.xs)
                Divider()
            }
            loadSummary(timed: timed, blocks: blocks, interval: interval, calendar: calendar)
            DayTimeline(day: day, events: timed, blocks: blocks, calendar: calendar,
                        scrollToMinutes: app.preferences.planner.dayStartMinutes,
                        onEvent: { editor = .existing($0) }, onBlock: { editingBlock = $0 })
        }
        .background(StandardColor.background.ignoresSafeArea())
        // Pull down on the timeline: the calendar accounts sync and the day is read again.
        .refreshable { await app.refreshCalendars() }
        .navigationTitle(day.formatted(.dateTime.month(.wide).year()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Today") { day = calendar.startOfDay(for: Date()) }
                    .disabled(calendar.isDateInToday(day))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { app.showsDayPlanner = true } label: { Image(systemName: "sun.horizon") }
                    .accessibilityLabel("Day planner")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { planning = true } label: { Image(systemName: "wand.and.stars") }
                    .accessibilityLabel("Plan my day")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Event", systemImage: "calendar.badge.plus") { editor = .new(day) }
                    Button("Time block", systemImage: "rectangle.badge.plus") { newBlock = true }
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add")
            }
        }
        .sheet(item: $editor) { EventEditor(target: $0) }
        .sheet(isPresented: $planning) { PlanDaySheet(day: day, events: timed) }
        .sheet(isPresented: $newBlock) { TimeBlockEditor(block: nil, day: day) }
        .sheet(item: $editingBlock) { TimeBlockEditor(block: $0, day: day) }
        .errorAlert($error)
        .task(id: TaskKey(day: day, revision: app.store.changes.revision, external: app.externalChangeCount,
                          showReminders: app.preferences.showAppleReminders)) {
            loadAppleEvents(calendar: calendar)
            await loadReminders(calendar: calendar)
        }
    }

    private struct TaskKey: Equatable {
        var day: Date
        var revision: Int
        var external: Int
        var showReminders: Bool
    }

    /// Open Apple Reminders due on the selected day; on today also the overdue ones.
    private func loadReminders(calendar: Calendar) async {
        guard app.preferences.showAppleReminders else {
            reminders = []
            return
        }
        let start = calendar.startOfDay(for: day)
        let end = DayMath.addDays(1, to: start, calendar: calendar)
        reminders = await app.appleReminders.openReminders(dueFrom: calendar.isDateInToday(day) ? nil : start, to: end)
    }

    private func loadAppleEvents(calendar: Calendar) {
        let start = DayMath.addDays(-7, to: calendar.startOfDay(for: day), calendar: calendar)
        appleEvents = app.calendarProvider.events(in: DateInterval(start: start, end: DayMath.addDays(14, to: start, calendar: calendar)))
        dismissed = app.dismissedEvents(in: DayMath.dayInterval(containing: day, calendar: calendar))
    }

    private func loadSummary(timed: [AgendaEvent], blocks: [TimeBlock], interval: DateInterval, calendar: Calendar) -> some View {
        let window = app.preferences.workWindow(on: day, calendar: calendar)
        let fixed = timed.compactMap { IntervalMath.clamp($0.interval, to: window) }
        let taskMinutes = blocks.filter { $0.kind == .task || $0.kind == .focus }.reduce(0) { $0 + Int($1.end.timeIntervalSince($1.start) / 60) }
        let load = DayLoadAnalyzer.analyze(window: window, fixed: fixed, taskMinutes: taskMinutes)
        return HStack(spacing: StandardSpacing.s) {
            Text(load.level.title).font(StandardFont.footnote.weight(.medium))
            Text("·").foregroundStyle(StandardColor.textTertiary)
            Text("\(DurationText.hoursMinutes(Double(load.freeMinutes) * 60)) free in working hours")
                .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            Spacer()
        }
        .padding(.horizontal, StandardSpacing.screenMargin)
        .padding(.vertical, StandardSpacing.xs)
        .accessibilityElement(children: .combine)
    }
}

extension DayLoad.Level {
    var title: String {
        switch self {
        case .light: "Light day"
        case .balanced: "Balanced day"
        case .full: "Full day"
        case .overloaded: "Overloaded"
        }
    }
}

/// The selected day's week. Tap a day to open it; swipe for the previous or next week
/// (VoiceOver: the actions "Previous week" and "Next week" on every day).
struct WeekStrip: View {
    @Binding var selected: Date
    let calendar: Calendar
    @ScaledMetric(relativeTo: .callout) var circle: CGFloat = 34

    var body: some View {
        let days = CalendarGrid.weekDays(containing: selected, calendar: calendar)
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { day in
                let isSelected = calendar.isDate(day, inSameDayAs: selected)
                let isToday = calendar.isDateInToday(day)
                Button { selected = day } label: {
                    VStack(spacing: 4) {
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(StandardFont.caption)
                            .foregroundStyle(StandardColor.textSecondary)
                        // The circle is drawn behind the number, not as part of its frame, so the
                        // number always sits on one solid colour.
                        ZStack {
                            Circle()
                                .fill(isSelected ? StandardColor.charcoal : (isToday ? StandardColor.surface : Color.clear))
                                .frame(width: circle, height: circle)
                            Text(day.formatted(.dateTime.day()))
                                .font(StandardFont.callout.weight(isSelected || isToday ? .semibold : .regular))
                                .foregroundStyle(isSelected ? StandardColor.background : StandardColor.textPrimary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityAction(named: "Previous week") { shift(-7) }
                .accessibilityAction(named: "Next week") { shift(7) }
            }
        }
        .foregroundStyle(StandardColor.textPrimary)
        .gesture(DragGesture(minimumDistance: 30).onEnded { value in
            if value.translation.width < -50 { shift(7) }
            if value.translation.width > 50 { shift(-7) }
        })
    }

    private func shift(_ days: Int) {
        selected = DayMath.addDays(days, to: selected, calendar: calendar)
    }
}

/// 24-hour timeline with appointments and time blocks laid out in columns where they overlap.
struct DayTimeline: View {
    let day: Date
    let events: [AgendaEvent]
    let blocks: [TimeBlock]
    let calendar: Calendar
    let scrollToMinutes: Int
    let onEvent: (AgendaEvent) -> Void
    let onBlock: (TimeBlock) -> Void

    private let hourHeight: CGFloat = 60
    /// Width of the hour labels' column; grows with Dynamic Type so "10 AM" is never cut off.
    @ScaledMetric(relativeTo: .caption) var gutter: CGFloat = 52

    private struct Item: Identifiable {
        var id: String
        var title: String
        var subtitle: String
        var start: Date
        var end: Date
        var colorHex: String?
        var isBlock: Bool
        var event: AgendaEvent?
        var block: TimeBlock?
    }

    var body: some View {
        let dayStart = calendar.startOfDay(for: day)
        let items = events.map { Item(id: $0.id, title: $0.title, subtitle: $0.location ?? $0.calendarName ?? "", start: $0.start, end: $0.end,
                                      colorHex: $0.colorHex, isBlock: false, event: $0, block: nil) }
            + blocks.map { Item(id: "block-\($0.id)", title: $0.title, subtitle: $0.kind.title, start: $0.start, end: $0.end,
                                colorHex: $0.colorHex, isBlock: true, event: nil, block: $0) }
        let placements = EventColumnLayout.layout(items.map {
            AgendaEvent(id: $0.id, title: $0.title, start: $0.start, end: max($0.end, $0.start.addingTimeInterval(15 * 60)), source: .standard)
        })
        ScrollViewReader { proxy in
            ScrollView {
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { hour in
                            // The hour's line runs along the top of its row and its label sits just
                            // below the line, inside the row, so no label overlaps the row above.
                            HStack(alignment: .top, spacing: StandardSpacing.xs) {
                                Text(DayMath.date(on: dayStart, minutesSinceMidnight: hour * 60, calendar: calendar).formatted(.dateTime.hour()))
                                    .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                                    .lineLimit(1)
                                    .frame(width: gutter - StandardSpacing.xs, alignment: .trailing)
                                    .padding(.top, 3)
                                    // A visual scale: each event and block reads its own times, and
                                    // 24 hour stops would bury them for VoiceOver.
                                    .accessibilityHidden(true)
                                Rectangle().fill(StandardColor.separator).frame(height: 1)
                            }
                            .frame(height: hourHeight, alignment: .top)
                            .id(hour)
                        }
                    }
                    GeometryReader { geometry in
                        let width = geometry.size.width - gutter - StandardSpacing.xs
                        ForEach(items) { item in
                            let placement = placements[item.id]
                            let columns = CGFloat(max(placement?.columnCount ?? 1, 1))
                            let column = CGFloat(placement?.column ?? 0)
                            let top = minutes(from: dayStart, to: max(item.start, dayStart))
                            let bottom = minutes(from: dayStart, to: min(item.end, DayMath.addDays(1, to: dayStart, calendar: calendar)))
                            let height = max(CGFloat(bottom - top) / 60 * hourHeight, 22)
                            Button {
                                if let event = item.event { onEvent(event) } else if let block = item.block { onBlock(block) }
                            } label: {
                                TimelineCard(title: item.title, subtitle: item.subtitle, time: DayText.timeRange(item.start, item.end),
                                             colorHex: item.colorHex, isBlock: item.isBlock, compact: height < 44)
                            }
                            .buttonStyle(.plain)
                            .eventRelevanceMenu(item.event)
                            .frame(width: width / columns - 2, height: height)
                            .offset(x: gutter + column * width / columns, y: CGFloat(top) / 60 * hourHeight)
                        }
                        if calendar.isDateInToday(day) {
                            TimelineView(.periodic(from: .now, by: 60)) { context in
                                let y = CGFloat(minutes(from: dayStart, to: context.date)) / 60 * hourHeight
                                HStack(spacing: 0) {
                                    Circle().fill(StandardColor.destructive).frame(width: 7, height: 7)
                                    Rectangle().fill(StandardColor.destructive).frame(height: 1)
                                }
                                .offset(x: gutter - 3, y: y - 3)
                                .accessibilityHidden(true)
                            }
                        }
                    }
                }
                .frame(height: hourHeight * 24)
                .padding(.trailing, StandardSpacing.m)
                .padding(.vertical, StandardSpacing.s)
            }
            .onAppear { proxy.scrollTo(max(0, scrollToMinutes / 60 - 1), anchor: .top) }
            .onChange(of: day) { _, _ in proxy.scrollTo(max(0, scrollToMinutes / 60 - 1), anchor: .top) }
        }
    }

    private func minutes(from start: Date, to date: Date) -> Int {
        max(0, Int(date.timeIntervalSince(start) / 60))
    }
}

struct TimelineCard: View {
    let title: String
    let subtitle: String
    let time: String
    let colorHex: String?
    let isBlock: Bool
    let compact: Bool

    var body: some View {
        let tint = StandardColor.category(colorHex ?? (isBlock ? "#A88B57" : nil))
        HStack(spacing: 0) {
            Rectangle().fill(tint).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(StandardFont.footnote.weight(.medium)).lineLimit(compact ? 1 : 2)
                if !compact {
                    Text(time).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                    if !subtitle.isEmpty { Text(subtitle).font(StandardFont.caption).foregroundStyle(StandardColor.textTertiary).lineLimit(1) }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(tint.opacity(isBlock ? 0.10 : 0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        // Opaque underneath the tint, so the hour lines do not run through the text.
        .background(StandardColor.background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            if isBlock {
                RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(tint.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(time)\(isBlock ? ", time block" : "")")
    }
}

extension TimeBlockKind {
    var title: String {
        switch self {
        case .task: "Task"
        case .focus: "Focus"
        case .break: "Break"
        case .personal: "Personal"
        }
    }
}

/// Apple Reminders due on the planner's day (read only), collapsed to one line by default.
struct AppleRemindersStrip: View {
    let reminders: [AppleReminder]
    let calendar: Calendar
    @State private var expanded = false

    var body: some View {
        let now = Date()
        let overdue = reminders.filter { $0.isOverdue(now: now, calendar: calendar) }.count
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                ForEach(reminders) { reminder in
                    HStack(spacing: StandardSpacing.s) {
                        Image(systemName: "circle").foregroundStyle(StandardColor.textTertiary).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(reminder.title).font(StandardFont.callout).lineLimit(2)
                            HStack(spacing: StandardSpacing.xxs) {
                                CategoryDot(reminder.listColorHex)
                                Text(detail(for: reminder, now: now))
                                    .font(StandardFont.caption)
                                    .foregroundStyle(reminder.isOverdue(now: now, calendar: calendar) ? StandardColor.warning : StandardColor.textSecondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("From Apple Reminders · read only").font(StandardFont.caption).foregroundStyle(StandardColor.textTertiary)
            }
            .padding(.top, StandardSpacing.xs)
        } label: {
            HStack(spacing: StandardSpacing.xs) {
                Image(systemName: "checklist").foregroundStyle(StandardColor.textSecondary)
                Text(reminders.count == 1 ? "1 reminder" : "\(reminders.count) reminders").font(StandardFont.footnote.weight(.medium))
                if overdue > 0 {
                    Text("· \(overdue) overdue").font(StandardFont.footnote).foregroundStyle(StandardColor.warning)
                }
            }
        }
        .tint(StandardColor.textSecondary)
    }

    private func detail(for reminder: AppleReminder, now: Date) -> String {
        var parts: [String] = []
        if !reminder.listTitle.isEmpty { parts.append(reminder.listTitle) }
        if let due = reminder.due {
            if reminder.isOverdue(now: now, calendar: calendar) {
                parts.append(calendar.isDateInToday(due) ? "Overdue \(due.formatted(date: .omitted, time: .shortened))" : "Overdue since \(due.formatted(.dateTime.day().month()))")
            } else if reminder.dueHasTime {
                parts.append(due.formatted(date: .omitted, time: .shortened))
            }
        }
        return parts.joined(separator: " · ")
    }
}
