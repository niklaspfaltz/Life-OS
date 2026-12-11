import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// The dashboard: a calm overview of today, built from the sections the user chose.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.standardDensity) private var density
    @State private var showingCustomize = false
    @State private var showingNewTask = false
    @State private var showingJournal = false
    @State private var showingStandby = false
    @State private var showingGuide = false
    @State private var addingEntryTo: CustomModule?
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        let now = Date()
        let calendar = app.store.tasks.calendar
        ScrollView {
            VStack(alignment: .leading, spacing: density.sectionSpacing) {
                header(now: now, calendar: calendar)
                if app.claudeRequestCount > 0 { claudeBanner }
                NextPrayerLine(now: now)
                if !app.transit.routes.isEmpty { TransitHomeCard(now: now) }
                if AppGuide.offersWhatsNew(seenVersion: app.preferences.guideVersionSeen,
                                           onboardingCompleted: app.preferences.onboardingCompleted) { whatsNew }
                ForEach(app.preferences.dashboardLayout.visibleSections) { section in
                    sectionView(section, now: now, calendar: calendar)
                }
                Button("Customize Home") { showingCustomize = true }
                    .buttonStyle(SecondaryButtonStyle())
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, StandardSpacing.screenMargin)
            .padding(.vertical, StandardSpacing.m)
        }
        .standardScreen()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: AppModule.self) { ModuleScreen(module: $0) }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink(value: AppModule.settings) { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingStandby = true } label: { Image(systemName: "display") }
                    .accessibilityLabel("Standby")
                    .accessibilityIdentifier("home.standby")
            }
        }
        .fullScreenCover(isPresented: $showingStandby) { StandbyView(start: app.preferences.standby.pages.first) }
        .sheet(isPresented: $showingCustomize) { DashboardCustomizeView() }
        .fullScreenCover(isPresented: $showingGuide) { AppGuideView(mode: .tour) }
        .sheet(isPresented: $showingNewTask) { TaskEditor(task: nil) }
        .sheet(isPresented: $showingJournal) { JournalEditor(entry: nil, day: Date()) }
        .sheet(item: $addingEntryTo) { module in CustomEntryEditor(module: module, entry: nil) }
        .errorAlert($error)
        .refreshable { app.refreshSnapshot(immediately: true) }
    }

    // MARK: Header

    private func header(now: Date, calendar: Calendar) -> some View {
        VStack(alignment: .leading, spacing: StandardSpacing.xxs) {
            // At accessibility sizes the spaced capitals of a long date ("WEDNESDAY, SEPTEMBER 30")
            // get clipped, so the line turns short and plain there.
            if dynamicTypeSize.isAccessibilitySize {
                Text(now.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                    .font(StandardFont.caption).tracking(0.8).foregroundStyle(StandardColor.textSecondary)
            }
            Text(GreetingPeriod(date: now, calendar: calendar).greeting(name: app.preferences.displayName.isEmpty ? nil : app.preferences.displayName))
                .font(StandardFont.display).foregroundStyle(StandardColor.textPrimary)
        }
        .padding(.top, StandardSpacing.s)
    }

    /// Shown once after an update that adds to the app guide, until opened or dismissed.
    private var whatsNew: some View {
        StandardCard {
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                HStack(spacing: StandardSpacing.s) {
                    Image(systemName: "sparkles").foregroundStyle(StandardColor.accent).accessibilityHidden(true)
                    Text("New in STANDARD").font(StandardFont.headline)
                }
                Text("Journal designs, a morning page and an evening reflection, plus a guide to everything STANDARD can do.")
                    .font(StandardFont.callout)
                    .foregroundStyle(StandardColor.textSecondary)
                HStack(spacing: StandardSpacing.s) {
                    Button("Take the tour") { showingGuide = true }
                        .buttonStyle(PrimaryButtonStyle())
                    Button("Not now") { app.preferences.guideVersionSeen = AppGuide.version }
                        .buttonStyle(SecondaryButtonStyle())
                }
            }
        }
    }

    private var claudeBanner: some View {
        NavigationLink {
            ClaudeRequestsView()
        } label: {
            StandardCard {
                HStack(spacing: StandardSpacing.s) {
                    Image(systemName: "sparkle").foregroundStyle(StandardColor.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Claude is waiting for you").font(StandardFont.headline)
                        Text(app.claudeRequestCount == 1 ? "One change needs your approval." : "\(app.claudeRequestCount) changes need your approval.")
                            .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(StandardColor.textTertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: Sections

    @ViewBuilder
    private func sectionView(_ section: DashboardSection, now: Date, calendar: Calendar) -> some View {
        switch section {
        case .todayOverview: overview(now: now, calendar: calendar)
        case .agenda: agenda(now: now, calendar: calendar)
        case .tasks: tasks(now: now)
        case .habits: habits(now: now, calendar: calendar)
        case .myModules: myModules(now: now)
        case .sleep: sleep
        case .goals: goals(now: now)
        case .focus: focus(now: now, calendar: calendar)
        case .dailyProgress: progress(now: now, calendar: calendar)
        case .quickActions: quickActions
        case .journalPrompt: journalPrompt(now: now, calendar: calendar)
        case .dayIdeas: dayIdeas(now: now, calendar: calendar)
        case .replies: MailWaitingCard(now: now)
        }
    }

    /// What could fill today's free time, with the kind of day; the day planner shows more.
    private func dayIdeas(now: Date, calendar: Calendar) -> some View {
        let today = app.dayOutlook.first { calendar.isDate($0.availability.day, inSameDayAs: now) }
        let items = Array((today?.suggestions ?? []).filter { $0.interval.end > now }.prefix(3))
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Ideas for today", actionTitle: "Plan day") { app.showsDayPlanner = true }
            StandardCard(padding: StandardSpacing.s) {
                VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                    if let today { DayKindLine(availability: today.availability).padding(.horizontal, StandardSpacing.xxs) }
                    if items.isEmpty {
                        Text(today == nil ? "Looking at your day…" : "Nothing to suggest right now.")
                            .font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary).padding(StandardSpacing.xxs)
                    } else {
                        DaySuggestionList(suggestions: items)
                    }
                }
            }
        }
    }

    private func todayEvents(now: Date, calendar: Calendar) -> [AgendaEvent] {
        let day = DayMath.dayInterval(containing: now, calendar: calendar)
        let own = app.store.planner.occurrences(in: day)
        let apple = app.todayAppleEvents.filter { $0.interval.intersects(day) }
        return CalendarGrid.deduplicate(own + apple).sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
    }

    private func overview(now: Date, calendar: Calendar) -> some View {
        let open = app.store.tasks.tasks(matching: TaskQuery(view: .today), now: now).filter { !$0.isCompleted }.count
        let next = todayEvents(now: now, calendar: calendar).first { !$0.isAllDay && $0.end > now }
        return StandardCard {
            StatRow {
                StatTile("Open today", value: "\(open)", footnote: open == 1 ? "task" : "tasks")
                StatTile("Next", value: next.map { $0.start.formatted(date: .omitted, time: .shortened) } ?? "—",
                         footnote: next?.title ?? "Nothing scheduled")
            }
        }
    }

    private func agenda(now: Date, calendar: Calendar) -> some View {
        let events = todayEvents(now: now, calendar: calendar)
        let blocks = app.store.planner.plan(for: now)?.sortedBlocks ?? []
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Agenda", actionTitle: "Planner") { app.pendingDeepLink = .module(.planner) }
            StandardCard(padding: StandardSpacing.s) {
                if events.isEmpty && blocks.isEmpty {
                    Text(app.calendarProvider.access.canRead ? "A clear day." : "A clear day. Connect Apple Calendar in Settings to see your appointments.")
                        .font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary).padding(StandardSpacing.xs)
                } else {
                    VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                        ForEach(events) { event in AgendaRow(event: event).eventRelevanceMenu(event) }
                        ForEach(blocks) { block in
                            HStack(spacing: StandardSpacing.s) {
                                RoundedRectangle(cornerRadius: 2).fill(StandardColor.accent.opacity(0.5)).frame(width: 3)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(block.title).font(StandardFont.callout)
                                    Text(DayText.timeRange(block.start, block.end)).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
        }
    }

    private func tasks(now: Date) -> some View {
        let items = Array(app.store.tasks.tasks(matching: TaskQuery(view: .today), now: now).filter { !$0.isCompleted }.prefix(5))
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Tasks", actionTitle: "Add") { showingNewTask = true }
            StandardCard(padding: StandardSpacing.xs) {
                if items.isEmpty {
                    Text("Nothing due today.").font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary).padding(StandardSpacing.s)
                } else {
                    VStack(spacing: 0) {
                        ForEach(items) { task in
                            TaskRow(task: task, error: $error)
                            if task.id != items.last?.id { Divider().padding(.leading, 44) }
                        }
                    }
                }
            }
        }
    }

    private func habits(now: Date, calendar: Calendar) -> some View {
        let due = app.store.habits.habits(scheduledOn: now)
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Habits")
            if due.isEmpty {
                StandardCard {
                    Text("No habits for today.").font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: StandardSpacing.s) {
                        ForEach(due) { habit in
                            let done = habit.isDone(on: now, calendar: calendar)
                            Button {
                                perform($error) { _ = try app.store.habits.toggle(habit, on: now) }
                                if !done { Haptics.success() }
                            } label: {
                                VStack(spacing: StandardSpacing.xs) {
                                    ZStack {
                                        Circle().fill(done ? StandardColor.category(habit.colorHex) : StandardColor.surfaceElevated)
                                        Circle().strokeBorder(StandardColor.separator)
                                        Image(systemName: habit.symbol)
                                            .foregroundStyle(done ? StandardColor.background : StandardColor.textPrimary)
                                    }
                                    .frame(width: 52, height: 52)
                                    Text(habit.name).font(StandardFont.caption).lineLimit(1).frame(width: 72)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(habit.name), \(done ? "done" : "not done")")
                            .accessibilityHint("Double-tap to toggle for today")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var sleep: some View {
        VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Sleep")
            StandardCard {
                if !app.preferences.healthConnected {
                    Text("Connect Apple Health in Settings to see your sleep.").font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                } else if let nights = app.recentSleep, let last = nights.last {
                    let summary = SleepAnalyzer.summary(of: nights, calendar: app.store.tasks.calendar)
                    StatRow {
                        StatTile("Last night", value: DurationText.hoursMinutes(last.asleep), provenance: .recorded)
                        StatTile("7-day average", value: summary.averageAsleep.map(DurationText.hoursMinutes) ?? "—")
                    }
                } else {
                    Text("No sleep recorded recently.").font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                }
            }
        }
    }

    /// The user's own modules that are shown on Home; nothing when there are none.
    @ViewBuilder
    private func myModules(now: Date) -> some View {
        let modules = app.store.custom.homeModules()
        if !modules.isEmpty {
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                SectionHeader("My modules", actionTitle: "All") { app.pendingDeepLink = .module(.modules) }
                StandardCard(padding: StandardSpacing.xs) {
                    VStack(spacing: 0) {
                        ForEach(modules) { module in
                            CustomModuleHomeRow(module: module, now: now) { addingEntryTo = module }
                            if module.id != modules.last?.id { Divider().padding(.leading, 52) }
                        }
                    }
                }
            }
        }
    }

    private func goals(now: Date) -> some View {
        let active = Array(app.store.goals.activeGoals().prefix(3))
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Goals", actionTitle: "All") { app.pendingDeepLink = .module(.goals) }
            StandardCard {
                if active.isEmpty {
                    Text("No active goals.").font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                } else {
                    VStack(spacing: StandardSpacing.s) {
                        ForEach(active) { goal in
                            let snapshot = goal.snapshot
                            HStack(spacing: StandardSpacing.s) {
                                ProgressRing(progress: snapshot.progress).frame(width: 28, height: 28)
                                Text(goal.title).font(StandardFont.callout).lineLimit(1)
                                Spacer()
                                Text("\(Int((snapshot.progress * 100).rounded()))%").font(StandardFont.footnote.monospacedDigit())
                                    .foregroundStyle(StandardColor.textSecondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func focus(now: Date, calendar: Calendar) -> some View {
        let today = DayMath.dayInterval(containing: now, calendar: calendar)
        let minutes = Int(app.store.focus.sessions(in: today).reduce(0) { $0 + $1.focusedSeconds } / 60)
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Focus")
            StandardCard {
                if let state = app.focus.state, app.focus.isActive {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(state.phase == .focus ? "Focusing" : "Break").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                                Text(DurationText.clock(state.remaining(now: context.date))).font(StandardFont.metric)
                            }
                            Spacer()
                            Button(state.status == .paused ? "Resume" : "Pause") {
                                if state.status == .paused { app.focus.resume() } else { app.focus.pause() }
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                } else {
                    HStack {
                        StatTile("Today", value: "\(minutes) min")
                        Spacer()
                        Button("Start \(app.preferences.focus.focusMinutes) min") {
                            app.focus.start(configuration: app.preferences.focus, label: nil, category: nil, taskID: nil)
                        }
                        .buttonStyle(PrimaryButtonStyle())
                    }
                }
            }
        }
    }

    private func progress(now: Date, calendar: Calendar) -> some View {
        let tasks = DailyTaskProgress.compute(tasks: app.store.tasks.snapshots(of: app.store.tasks.allTasks()), now: now, calendar: calendar)
        let habits = HabitDayProgress.compute(habits: app.store.habits.habits().map(\.snapshot), day: now, calendar: calendar)
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Daily progress")
            StandardCard {
                HStack(spacing: StandardSpacing.l) {
                    progressItem("Tasks", fraction: tasks.fraction, detail: "\(tasks.completed) of \(tasks.total)")
                    progressItem("Habits", fraction: habits.fraction, detail: "\(habits.done) of \(habits.due)")
                }
            }
        }
    }

    private func progressItem(_ title: String, fraction: Double, detail: String) -> some View {
        HStack(spacing: StandardSpacing.s) {
            ProgressRing(progress: fraction, lineWidth: 4).frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(StandardFont.callout)
                Text(detail).font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Quick actions")
            // Four across; two across at large text sizes so the titles stay whole.
            let columns = dynamicTypeSize >= .xxLarge ? 2 : 4
            ColumnsLayout(columns: columns) {
                QuickActionButton("Task", symbol: "plus") { showingNewTask = true }
                QuickActionButton("Journal", symbol: "square.and.pencil") { showingJournal = true }
                QuickActionButton("Focus", symbol: "timer") { app.pendingDeepLink = .module(.focus) }
                QuickActionButton("Plan", symbol: "calendar") { app.pendingDeepLink = .module(.planner) }
            }
        }
    }

    /// Today's prompt in the chosen journal style; after the evening journal time it offers the
    /// evening reflection instead, until it is written.
    private func journalPrompt(now: Date, calendar: Calendar) -> some View {
        let entries = app.store.journal.entries(on: now)
        let schedule = app.preferences.journalSchedule
        let moment = JournalMoment.of(now, calendar: calendar)
        let minutes = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let reflectionDue = schedule.includes(.evening) && minutes >= schedule.eveningMinutes
            && !entries.contains { JournalMoment.of($0.createdAt, calendar: calendar) == .evening }
        let written = !entries.isEmpty
        let theme = JournalTheme(app.preferences.journalStyle)
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader(reflectionDue ? JournalMoment.evening.title : "Journal")
            Button {
                if reflectionDue { app.showsEveningReflection = true } else { showingJournal = true }
            } label: {
                VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                    Text(reflectionDue ? "How did today go? Look back at your plan and your free time."
                         : written ? "You wrote today. Add more?" : JournalPrompts.prompt(for: now, moment: moment, calendar: calendar))
                        .font(theme.font().italic())
                        .foregroundStyle(theme.ink)
                        .multilineTextAlignment(.leading)
                    Text("Streak: \(app.store.journal.writingStreak(today: now)) days").font(StandardFont.caption)
                        .foregroundStyle(theme.secondaryInk)
                }
                .padding(StandardSpacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(JournalPaper(theme: theme))
                .clipShape(RoundedRectangle(cornerRadius: StandardRadius.large, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}

/// One event in a list.
struct AgendaRow: View {
    let event: AgendaEvent

    var body: some View {
        HStack(alignment: .top, spacing: StandardSpacing.s) {
            RoundedRectangle(cornerRadius: 2).fill(StandardColor.category(event.colorHex)).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(StandardFont.callout).foregroundStyle(StandardColor.textPrimary)
                Text(event.isAllDay ? "All day" : DayText.timeRange(event.start, event.end))
                    .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
                if let location = event.location, !location.isEmpty {
                    Text(location).font(StandardFont.caption).foregroundStyle(StandardColor.textTertiary).lineLimit(1)
                }
            }
            Spacer()
            if event.source == .apple {
                Image(systemName: "calendar").font(.caption).foregroundStyle(StandardColor.textTertiary)
                    .accessibilityLabel("Apple Calendar")
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Reorder and hide dashboard sections.
struct DashboardCustomizeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(app.preferences.dashboardLayout.order) { section in
                        Toggle(section.title, isOn: Binding(get: { app.preferences.dashboardLayout.isVisible(section) },
                                                            set: { app.preferences.dashboardLayout.setVisible(section, $0) }))
                    }
                    .onMove { app.preferences.dashboardLayout.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("Drag to reorder. Hidden sections stay available in their modules.")
                        .sectionText()
                }
                Section {
                    Button("Restore default layout") { app.preferences.dashboardLayout.reset() }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customize Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
