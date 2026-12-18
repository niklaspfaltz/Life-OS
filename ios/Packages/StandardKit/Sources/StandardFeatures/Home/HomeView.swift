import SwiftUI
import UniformTypeIdentifiers
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// The dashboard: a calm overview of today, built from the sections the user chose.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.standardDensity) private var density
    /// Home is being arranged: cards wobble, show − and can be dragged (touch and hold a card).
    @State private var editing = false
    @State private var showingGallery = false
    @State private var dragging: DashboardSection?
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var dragMetrics = HomeDragMetrics()
    @State private var edgeDirection = 0
    @State private var hovered: DashboardSection?
    @State private var loggingScreenTime = false
    @State private var loggingFreeTime = false
    @State private var showingNewTask = false
    @State private var showingJournal = false
    @State private var showingGuide = false
    @State private var addingEntryTo: CustomModule?
    @State private var error: String?

    var body: some View {
        let _ = app.store.changes.revision
        let now = Date()
        let calendar = app.store.tasks.calendar
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: density.sectionSpacing) {
                    if app.preferences.calmMode && !app.tour.isActive {
                        TimelineView(.everyMinute) { tick in
                            calmHome(now: tick.date, calendar: calendar)
                        }
                    } else {
                        regularHome(now: now, calendar: calendar)
                    }
                }
                .padding(.horizontal, StandardSpacing.screenMargin)
                .padding(.vertical, StandardSpacing.m)
            }
            .coordinateSpace(name: "homeScroll")
            .scrollPosition($scroll)
            .onScrollGeometryChange(for: CGRect.self) { geometry in
                CGRect(x: 0, y: geometry.contentOffset.y + geometry.contentInsets.top,
                       width: geometry.contentSize.height + geometry.contentInsets.bottom + geometry.contentInsets.top,
                       height: geometry.containerSize.height)
            } action: { _, metrics in
                dragMetrics.viewportHeight = metrics.height
                dragMetrics.scrollLimit = max(0, metrics.width - metrics.height)
                dragMetrics.scrollY = metrics.minY
            }
            .task(id: edgeDirection) {
                guard edgeDirection != 0 else { return }
                while !Task.isCancelled && dragging != nil {
                    let target = min(dragMetrics.scrollLimit, max(0, dragMetrics.scrollY + CGFloat(edgeDirection) * 9))
                    scroll.scrollTo(y: target)
                    try? await Task.sleep(for: .milliseconds(24))
                }
            }
            .onChange(of: dragging) { _, current in
                if current == nil { edgeDirection = 0; hovered = nil }
            }
            .tourOverlay(.home)
            // The hands-on tour points at a card further down: it scrolls into view.
            .onChange(of: app.tour.current?.id) { _, _ in
                guard app.tour.current?.anchor == HandsOnTour.dayIdeasAnchor,
                      app.preferences.dashboardLayout.visibleSections.contains(.dayIdeas) else { return }
                withAnimation(StandardMotion.spring) { scroller.scrollTo(DashboardSection.dayIdeas, anchor: .center) }
            }
        }
        .standardScreen()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: AppModule.self) { ModuleScreen(module: $0) }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if editing {
                    Button { showingGallery = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add widget")
                } else {
                    NavigationLink(value: AppModule.settings) { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if editing {
                    Button("Done") { endEditing() }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("home.doneEditing")
                } else {
                    Button {
                        withAnimation(.snappy) { app.preferences.calmMode.toggle() }
                    } label: {
                        Image(systemName: app.preferences.calmMode ? "leaf.fill" : "leaf")
                    }
                    .accessibilityLabel(app.preferences.calmMode ? "Turn off calm mode" : "Turn on calm mode")
                    .accessibilityIdentifier("home.toggleCalm")
                    .disabled(app.tour.isActive)
                    Button { StandbyPresenter.shared.show(page: nil, app: app) } label: { Image(systemName: "display") }
                        .accessibilityLabel("Standby")
                        .accessibilityIdentifier("home.standby")
                }
            }
        }
        .onDisappear { if editing { endEditing() } }
        .sheet(isPresented: $showingGallery) { HomeWidgetGallery() }
        .sheet(isPresented: $loggingScreenTime) { ScreenTimeLogSheet() }
        .sheet(isPresented: $loggingFreeTime) { FreeTimeEntrySheet(entry: nil) }
        .fullScreenCover(isPresented: $showingGuide) { AppGuideView(mode: .tour, startsHandsOnTour: true) }
        .sheet(isPresented: $showingNewTask) { TaskEditor(task: nil) }
        .sheet(isPresented: $showingJournal) { JournalEditor(entry: nil, day: Date()) }
        .sheet(item: $addingEntryTo) { module in CustomEntryEditor(module: module, entry: nil) }
        .errorAlert($error)
        .refreshable {
            await app.refreshHome()
            app.tour.record(.homeRefreshed)
        }
    }

    // MARK: Header

    @ViewBuilder
    private func regularHome(now: Date, calendar: Calendar) -> some View {
        header(now: now, calendar: calendar)
            // One element: the "Edit Home" action on the date line alone made a 14 pt
            // tap target (accessibility audit, hit area).
            .accessibilityElement(children: .combine)
            .contentShape(Rectangle())
            .onLongPressGesture { beginEditing() }
            .accessibilityAction(named: "Edit Home") { beginEditing() }
        if editing {
            Text("Drag cards to move them. Tap − to remove one, + to add widgets.")
                .font(StandardFont.footnote)
                .foregroundStyle(StandardColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            if app.claudeRequestCount > 0 { claudeBanner }
            NextPrayerLine(now: now)
            TimelineView(.everyMinute) { tick in
                if calendar.component(.hour, from: tick.date) >= 17 {
                    BedtimeCard(now: tick.date)
                }
            }
            if !app.transit.routes.isEmpty {
                TimelineView(.everyMinute) { tick in TransitHomeCard(now: tick.date) }
            }
            if AppGuide.offersWhatsNew(seenVersion: app.preferences.guideVersionSeen,
                                       onboardingCompleted: app.preferences.onboardingCompleted) { whatsNew }
        }
        cards(now: now, calendar: calendar)
        if editing {
            HStack(spacing: StandardSpacing.s) {
                Button("Add widget") { showingGallery = true }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("home.addWidget")
                Button("Done") { endEditing() }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .frame(maxWidth: .infinity)
        } else {
            Button("Edit Home") { beginEditing() }
                .buttonStyle(SecondaryButtonStyle())
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("home.edit")
        }
    }

    private func calmHome(now: Date, calendar: Calendar) -> some View {
        let _ = app.externalChangeCount
        let end = DayMath.addDays(30, to: now, calendar: calendar)
        let next = DailyBriefing.nextAppointment(events: app.upcomingEvents(hours: 24 * 31, now: now),
                                                  rules: app.preferences.planning.rules, from: now, before: end)
        return VStack(alignment: .leading, spacing: density.sectionSpacing) {
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                SectionHeader("Next appointment", actionTitle: "Planner") { app.pendingDeepLink = .module(.planner) }
                StandardCard {
                    if let next {
                        VStack(alignment: .leading, spacing: StandardSpacing.xs) {
                            Text(next.title).font(StandardFont.headline)
                            Text(next.start.formatted(date: .abbreviated, time: .shortened))
                                .font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                        }
                    } else {
                        Text("No appointments in the next 30 days.").foregroundStyle(StandardColor.textSecondary)
                    }
                }
            }
            tasks(now: now, limit: 3)
            habits(now: now, calendar: calendar)
        }
    }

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
                    Text("New in Life OS").font(StandardFont.headline)
                }
                Text("The weather where you are, on Home. Ideas for your free time that fit what matters to you and the weather, straight into your calendar. Time in your day plan to answer mail, and new journal questions and templates. After the guide, a hands-on tour shows each gesture on the real screens.")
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

    // MARK: Cards and editing

    /// The cards the user put on Home, small ones two to a row (one per row at the largest
    /// text sizes, so their words stay whole).
    private func cards(now: Date, calendar: Calendar) -> some View {
        let layout = app.preferences.dashboardLayout
        return HomeCardsLayout(spacing: density.sectionSpacing, pairsSmallCards: !dynamicTypeSize.isAccessibilitySize) {
            ForEach(layout.visibleSections) { section in
                let size = layout.size(of: section)
                card(section, size: size, now: now, calendar: calendar)
                    .modifier(HomeCardChrome(section: section, size: size, editing: editing,
                                             onEdit: beginEditing,
                                             onRemove: { remove(section) },
                                             onResize: { resize(section, to: $0) },
                                             // SwiftUI asks for the drag when a touch and hold opens the
                                             // card's menu, before any move: arranging starts only once
                                             // the card is dragged onto another one (below).
                                             onDragStart: { dragging = section; hovered = nil },
                                             onShift: { offset in
                                                 withAnimation(.snappy) { app.preferences.dashboardLayout.shift(section, by: offset) }
                                             }))
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("homeScroll")) } action: {
                    dragMetrics.cardFrames[section] = $0
                }
                .onDrop(of: [UTType.text], delegate: HomeCardDropDelegate(
                    target: section, dragging: $dragging,
                    hover: { localY in
                        guard let localY, let frame = dragMetrics.cardFrames[section] else {
                            edgeDirection = 0
                            return
                        }
                        let y = frame.minY + localY
                        edgeDirection = y < 72 ? -1 : y > dragMetrics.viewportHeight - 72 ? 1 : 0
                    },
                    move: { moving, target in
                        guard hovered != target else { return }
                        hovered = target
                        if !editing { beginEditing() }
                        withAnimation(.snappy(duration: 0.22)) { app.preferences.dashboardLayout.move(moving, to: target) }
                    }))
                .accessibilityIdentifier("home.card.\(section.rawValue)")
                    .tourAnchor(tourAnchor(for: section, in: layout))
                    .id(section)
                    .layoutValue(key: HomeCardSizeKey.self, value: size)
            }
        }
    }

    @ViewBuilder
    private func card(_ section: DashboardSection, size: HomeCardSize, now: Date, calendar: Calendar) -> some View {
        if size == .small {
            smallCard(section, now: now, calendar: calendar)
        } else if editing, let text = emptyCardText(section) {
            // A card that shows nothing right now still needs a place to be moved or removed.
            VStack(alignment: .leading, spacing: StandardSpacing.s) {
                SectionHeader(section.title)
                StandardCard {
                    Text(text).font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                }
            }
        } else {
            sectionView(section, now: now, calendar: calendar)
        }
    }

    /// What a card that is empty right now is for (only cards that can be empty).
    private func emptyCardText(_ section: DashboardSection) -> String? {
        switch section {
        case .myModules where app.store.custom.homeModules().isEmpty: "Shows the modules you put on Home."
        case .replies where !app.mail.hasAccounts: "Shows mail that waits for your reply, once a mailbox is connected in Settings."
        default: nil
        }
    }

    /// The card the hands-on tour points at: the first one (touch and hold, pull down) and the
    /// day's ideas.
    private func tourAnchor(for section: DashboardSection, in layout: DashboardLayout) -> String? {
        if section == layout.visibleSections.first { return HandsOnTour.firstCardAnchor }
        return section == .dayIdeas ? HandsOnTour.dayIdeasAnchor : nil
    }

    private func beginEditing() {
        guard !editing else { return }
        Haptics.selection()
        withAnimation(.snappy) { editing = true }
        app.tour.record(.homeEditStarted)
    }

    private func endEditing() {
        dragging = nil
        withAnimation(.snappy) { editing = false }
        app.tour.record(.homeEditEnded)
    }

    private func remove(_ section: DashboardSection) {
        withAnimation(.snappy) { app.preferences.dashboardLayout.setVisible(section, false) }
    }

    private func resize(_ section: DashboardSection, to size: HomeCardSize) {
        withAnimation(.snappy) { app.preferences.dashboardLayout.setSize(size, for: section) }
    }

    // MARK: Sections

    @ViewBuilder
    private func sectionView(_ section: DashboardSection, now: Date, calendar: Calendar) -> some View {
        switch section {
        case .todayOverview: overview(now: now, calendar: calendar)
        case .weather: WeatherCard(size: .wide, now: now)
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
        case .screenTime: screenTime(now: now, calendar: calendar)
        case .freeTime: freeTime(now: now)
        case .flipClock: FlipClockWidget(size: .wide)
        }
    }

    // MARK: Small widgets

    @ViewBuilder
    private func smallCard(_ section: DashboardSection, now: Date, calendar: Calendar) -> some View {
        switch section {
        case .todayOverview: smallToday(now: now, calendar: calendar)
        case .weather: WeatherCard(size: .small, now: now)
        case .habits: smallHabits(now: now, calendar: calendar)
        case .sleep: smallSleep
        case .focus: smallFocus(now: now, calendar: calendar)
        case .dailyProgress: smallProgress(now: now, calendar: calendar)
        case .screenTime: smallScreenTime(now: now, calendar: calendar)
        case .freeTime: smallFreeTime(now: now)
        case .flipClock: FlipClockWidget(size: .small)
        default: sectionView(section, now: now, calendar: calendar)
        }
    }

    /// A small widget that opens a module when tapped.
    private func linkedWidget<Content: View>(_ title: String, symbol: String, opens module: AppModule,
                                             @ViewBuilder content: () -> Content) -> some View {
        let inside = content()
        return Button { app.pendingDeepLink = .module(module) } label: {
            SmallWidgetCard(title, symbol: symbol) { inside }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens \(module.title)")
    }

    private func smallToday(now: Date, calendar: Calendar) -> some View {
        let open = app.store.tasks.tasks(matching: TaskQuery(view: .today), now: now).filter { !$0.isCompleted }.count
        let next = todayEvents(now: now, calendar: calendar).first { !$0.isAllDay && $0.end > now }
        return linkedWidget("Today", symbol: "sun.max", opens: .tasks) {
            Text("\(open)").font(StandardFont.metric)
            Text(open == 1 ? "task open" : "tasks open").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            Spacer(minLength: 0)
            if let next {
                Text("\(next.start.formatted(date: .omitted, time: .shortened)) \(next.title)")
                    .font(StandardFont.footnote).lineLimit(2)
            } else {
                Text("Nothing scheduled").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            }
        }
    }

    private func smallHabits(now: Date, calendar: Calendar) -> some View {
        let due = app.store.habits.habits(scheduledOn: now)
        let done = due.filter { $0.isDone(on: now, calendar: calendar) }.count
        return linkedWidget("Habits", symbol: "circle.dashed", opens: .habits) {
            Spacer(minLength: 0)
            if due.isEmpty {
                Text("No habits for today.").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            } else {
                HStack(spacing: StandardSpacing.s) {
                    ProgressRing(progress: Double(done) / Double(due.count), lineWidth: 5).frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(done) of \(due.count)").font(StandardFont.headline.monospacedDigit())
                        Text("done today").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                    }
                }
            }
        }
    }

    private var smallSleep: some View {
        linkedWidget("Sleep", symbol: "bed.double", opens: .health) {
            if !app.preferences.healthConnected {
                Text("Connect Apple Health in Settings.").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            } else if let nights = app.recentSleep, let last = nights.last {
                let summary = SleepAnalyzer.summary(of: nights, calendar: app.store.tasks.calendar)
                Spacer(minLength: 0)
                Text(DurationText.hoursMinutes(last.asleep)).font(StandardFont.metric).minimumScaleFactor(0.7).lineLimit(1)
                Text("last night").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                if let average = summary.averageAsleep {
                    Text("Average \(DurationText.hoursMinutes(average))").font(StandardFont.footnote)
                        .foregroundStyle(StandardColor.textSecondary)
                }
            } else {
                Text("No sleep recorded recently.").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            }
        }
    }

    private func smallFocus(now: Date, calendar: Calendar) -> some View {
        let today = DayMath.dayInterval(containing: now, calendar: calendar)
        let minutes = Int(app.store.focus.sessions(in: today).reduce(0) { $0 + $1.focusedSeconds } / 60)
        return SmallWidgetCard("Focus", symbol: "timer") {
            if let state = app.focus.state, app.focus.isActive {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.phase == .focus ? "Focusing" : "Break").font(StandardFont.footnote)
                            .foregroundStyle(StandardColor.textSecondary)
                        Text(DurationText.clock(state.remaining(now: context.date))).font(StandardFont.metric)
                    }
                }
                Spacer(minLength: 0)
                Button(state.status == .paused ? "Resume" : "Pause") {
                    if state.status == .paused { app.focus.resume() } else { app.focus.pause() }
                }
                .buttonStyle(SecondaryButtonStyle())
            } else {
                Text("\(minutes) min").font(StandardFont.metric)
                Text("today").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                Spacer(minLength: 0)
                Button("Start \(app.preferences.focus.focusMinutes) min") {
                    app.focus.start(configuration: app.preferences.focus, label: nil, category: nil, taskID: nil)
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    private func smallProgress(now: Date, calendar: Calendar) -> some View {
        let tasks = DailyTaskProgress.compute(tasks: app.store.tasks.snapshots(of: app.store.tasks.allTasks()), now: now, calendar: calendar)
        let habits = HabitDayProgress.compute(habits: app.store.habits.habits().map(\.snapshot), day: now, calendar: calendar)
        return linkedWidget("Daily progress", symbol: "chart.pie", opens: .insights) {
            Spacer(minLength: 0)
            HStack(spacing: StandardSpacing.m) {
                smallRing("Tasks", fraction: tasks.fraction, detail: "\(tasks.completed)/\(tasks.total)")
                smallRing("Habits", fraction: habits.fraction, detail: "\(habits.done)/\(habits.due)")
            }
        }
    }

    private func smallRing(_ title: String, fraction: Double, detail: String) -> some View {
        VStack(spacing: StandardSpacing.xxs) {
            ZStack {
                ProgressRing(progress: fraction, lineWidth: 4)
                Text(detail).font(StandardFont.caption.monospacedDigit()).minimumScaleFactor(0.6).lineLimit(1).padding(6)
            }
            .frame(width: 52, height: 52)
            Text(title).font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Screen time

    /// What was logged from iOS Screen Time today against the daily goal; iOS does not let apps
    /// read Screen Time, so the number is the one the user copied in.
    private func screenTime(now: Date, calendar: Calendar) -> some View {
        let settings = app.preferences.screenTime
        let today = settings.minutes(on: now, calendar: calendar)
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Screen time", actionTitle: "Log") { loggingScreenTime = true }
            Button { app.pendingDeepLink = .module(.screenTime) } label: {
                StandardCard {
                    VStack(alignment: .leading, spacing: StandardSpacing.s) {
                        HStack(spacing: StandardSpacing.m) {
                            screenTimeRing(settings, today: today)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(today.map(ScreenTimeSettings.duration) ?? "Not logged today").font(StandardFont.headline)
                                Text(screenTimeDetail(settings, now: now, calendar: calendar))
                                    .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                            }
                            Spacer(minLength: 0)
                        }
                        if let window = settings.activeWindow(at: now, calendar: calendar) {
                            Label("Phone-free now: \(window.name) until \(ScreenTimeSettings.clock(window.endMinutes))", systemImage: "iphone.slash")
                                .font(StandardFont.footnote).foregroundStyle(StandardColor.accent)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Screen time")
        }
    }

    private func smallScreenTime(now: Date, calendar: Calendar) -> some View {
        let settings = app.preferences.screenTime
        let today = settings.minutes(on: now, calendar: calendar)
        return SmallWidgetCard("Screen time", symbol: "hourglass") {
            HStack(spacing: StandardSpacing.s) {
                screenTimeRing(settings, today: today)
                Text(today.map(ScreenTimeSettings.duration) ?? "Not logged").font(StandardFont.headline)
                    .minimumScaleFactor(0.8)
            }
            Text(screenTimeDetail(settings, now: now, calendar: calendar))
                .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary).lineLimit(2)
            Spacer(minLength: 0)
            Button("Log") { loggingScreenTime = true }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityLabel("Log screen time")
        }
    }

    @ViewBuilder
    private func screenTimeRing(_ settings: ScreenTimeSettings, today: Int?) -> some View {
        if settings.uses(.dailyLimit) {
            let over = (today ?? 0) > settings.dailyGoalMinutes
            ProgressRing(progress: Double(today ?? 0) / Double(max(settings.dailyGoalMinutes, 1)), lineWidth: 5,
                         tint: over ? StandardColor.warning : StandardColor.accent)
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
        }
    }

    private func screenTimeDetail(_ settings: ScreenTimeSettings, now: Date, calendar: Calendar) -> String {
        if settings.uses(.dailyLimit) { return "Goal \(ScreenTimeSettings.duration(settings.dailyGoalMinutes))" }
        if let average = settings.average(weekEndingOn: now, calendar: calendar) {
            return "Average \(ScreenTimeSettings.duration(average)) a day"
        }
        return "Copy it from iOS Screen Time."
    }

    // MARK: Free time

    private func freeTimeWeek(now: Date) -> FreeTimeWeek {
        FreeTimeWeek.build(containing: now, entries: app.store.freeTime.entries(forWeekOf: now).map(\.snapshot),
                           profile: app.preferences.freeTime, calendar: app.store.freeTime.calendar)
    }

    /// This week's free time as one bar, with how much of it was unproductive.
    private func freeTime(now: Date) -> some View {
        let week = freeTimeWeek(now: now)
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Free time", actionTitle: "Log") { loggingFreeTime = true }
            Button { app.pendingDeepLink = .module(.freeTime) } label: {
                StandardCard {
                    VStack(alignment: .leading, spacing: StandardSpacing.s) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(week.isEmpty ? "Nothing logged this week" : "\(FreeTimeLog.duration(week.totals.total)) this week")
                                .font(StandardFont.headline)
                            Spacer(minLength: 0)
                            if week.totals.unproductive > 0 {
                                Text("\(FreeTimeLog.duration(week.totals.unproductive)) unproductive")
                                    .font(StandardFont.footnote).foregroundStyle(StandardColor.warning)
                            }
                        }
                        if !week.isEmpty { FreeTimeShareBar(totals: week.totals).frame(height: 8) }
                        Text(freeTimeDetail(week)).font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Free time")
        }
    }

    private func smallFreeTime(now: Date) -> some View {
        let week = freeTimeWeek(now: now)
        return linkedWidget("Free time", symbol: AppModule.freeTime.symbol, opens: .freeTime) {
            Text(week.isEmpty ? "–" : FreeTimeLog.duration(week.totals.total)).font(StandardFont.headline).minimumScaleFactor(0.8)
            Text("this week").font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            Spacer(minLength: 0)
            if !week.isEmpty { FreeTimeShareBar(totals: week.totals).frame(height: 6) }
            Text(week.totals.unproductive > 0 ? "\(FreeTimeLog.duration(week.totals.unproductive)) unproductive" : "Log it in the evening")
                .font(StandardFont.footnote)
                .foregroundStyle(week.totals.unproductive > 0 ? StandardColor.warning : StandardColor.textSecondary)
                .lineLimit(2)
        }
    }

    private func freeTimeDetail(_ week: FreeTimeWeek) -> String {
        if week.isEmpty { return "Say in the evening reflection what you did and for how long." }
        if !week.unrated.isEmpty {
            return week.unrated.count == 1 ? "1 activity not rated yet" : "\(week.unrated.count) activities not rated yet"
        }
        return week.unproductiveComparison ?? "Every activity is rated."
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

    private func tasks(now: Date, limit: Int = 5) -> some View {
        let items = Array(app.store.tasks.tasks(matching: TaskQuery(view: .today), now: now).filter { !$0.isCompleted }.prefix(limit))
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

// Geometry updates on every scroll frame. Only the drop delegate and edge task need to read it.
private final class HomeDragMetrics {
    var scrollY: CGFloat = 0
    var scrollLimit: CGFloat = 0
    var viewportHeight: CGFloat = 0
    var cardFrames: [DashboardSection: CGRect] = [:]
}
