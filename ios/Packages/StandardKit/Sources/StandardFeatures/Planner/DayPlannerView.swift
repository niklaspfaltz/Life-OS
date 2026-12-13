import SwiftUI
import StandardCore
import StandardData
import StandardDesign
import StandardIntegrations

/// The day planner: what is on today (or tomorrow), when there is free time and what could
/// fill it. Opens by itself the first time STANDARD is used in the morning.
struct DayPlannerView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.standardDensity) private var density
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsTomorrow = false
    @State private var writingMorningPage = false
    /// A new calendar entry for the day shown (Life OS or Apple Calendar).
    @State private var newEntry: EventEditorTarget?
    @State private var error: String?

    var body: some View {
        let now = Date()
        let calendar = app.store.planner.calendar
        let outlook = app.dayOutlook.first { calendar.isDate($0.availability.day, inSameDayAs: showsTomorrow ? DayMath.addDays(1, to: now, calendar: calendar) : now) }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: density.sectionSpacing) {
                    header(now: now, calendar: calendar, outlook: outlook)
                    FlowLayout(spacing: StandardSpacing.xs) {
                        FilterChip("Today", selected: !showsTomorrow) { showsTomorrow = false }
                        FilterChip("Tomorrow", selected: showsTomorrow) { showsTomorrow = true }
                    }
                    if !showsTomorrow, JournalMoment.of(now, calendar: calendar) == .morning { MorningPrayerCard(now: now) }
                    if let outlook {
                        entries(outlook.availability)
                        freeTime(outlook.availability)
                        suggestions(outlook, now: now)
                        if !showsTomorrow { morningPage(now: now, calendar: calendar) }
                    } else {
                        StandardCard {
                            Text("Looking at your day…").font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary)
                        }
                    }
                    Text("Suggestions come from your tasks, habits, goals and ideas. Ideas you turned down come back in Settings → Planner → Day planner.")
                        .font(StandardFont.footnote)
                        .foregroundStyle(StandardColor.textSecondary)
                }
                .padding(.horizontal, StandardSpacing.screenMargin)
                .padding(.vertical, StandardSpacing.m)
            }
            .standardScreen()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { DayPlannerSettingsView() } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Day planner settings")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        newEntry = .new(showsTomorrow ? DayMath.addDays(1, to: calendar.startOfDay(for: now), calendar: calendar)
                                                      : calendar.startOfDay(for: now))
                    } label: {
                        Image(systemName: "calendar.badge.plus")
                    }
                    .accessibilityLabel("New calendar entry")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .errorAlert($error)
            .sheet(isPresented: $writingMorningPage) { JournalEditor(entry: nil, day: now, moment: .morning) }
            .sheet(item: $newEntry) { target in
                EventEditor(target: target) { app.refreshDayOutlook() }
            }
        }
        .onAppear { app.refreshDayOutlook() }
    }

    // MARK: Morning page

    /// When the user writes in the morning (Settings → Journal) and has not yet today.
    @ViewBuilder
    private func morningPage(now: Date, calendar: Calendar) -> some View {
        let journal = app.store.journal
        let written = journal.entries(on: now).contains { JournalMoment.of($0.createdAt, calendar: journal.calendar) == .morning }
        if app.preferences.journalSchedule.includes(.morning), !written, JournalMoment.of(now, calendar: calendar) == .morning {
            let theme = JournalTheme(app.preferences.journalStyle)
            Button { writingMorningPage = true } label: {
                HStack(spacing: StandardSpacing.s) {
                    Image(systemName: JournalMoment.morning.symbol).font(.title3).foregroundStyle(theme.ink)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(JournalMoment.morning.title).font(theme.font(.headline).weight(.semibold)).foregroundStyle(theme.ink)
                        Text(JournalPrompts.prompt(for: now, moment: .morning, calendar: calendar))
                            .font(theme.font(.callout)).foregroundStyle(theme.secondaryInk)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .padding(StandardSpacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(JournalPaper(theme: theme))
                .clipShape(RoundedRectangle(cornerRadius: StandardRadius.large, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Header

    private func header(now: Date, calendar: Calendar, outlook: DayOutlook?) -> some View {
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
            if let outlook { DayKindLine(availability: outlook.availability).padding(.top, StandardSpacing.xxs) }
        }
        .padding(.top, StandardSpacing.s)
    }

    // MARK: Calendar entries

    private func entries(_ day: DayAvailability) -> some View {
        VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader(showsTomorrow ? "Tomorrow" : "Today")
            StandardCard(padding: StandardSpacing.s) {
                if day.entries.isEmpty {
                    Text(app.calendarProvider.access.canRead ? "Nothing on the calendar." : "Nothing on the calendar. Connect Apple Calendar in Settings to see your appointments.")
                        .font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary).padding(StandardSpacing.xs)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(day.entries) { entry in
                            entryRow(entry)
                                .eventRelevanceMenu(app.todayAppleEvents.first { $0.id == entry.id })
                            if entry.id != day.entries.last?.id { Divider() }
                        }
                    }
                }
            }
            if !day.entries.isEmpty {
                Text("Tap a label to say what an entry means. Life OS remembers it for every entry with that title or calendar. Long-press an entry that doesn't concern you to leave it out.")
                    .font(StandardFont.footnote).foregroundStyle(StandardColor.textSecondary)
            }
        }
    }

    private func entryRow(_ entry: AvailabilityEntry) -> some View {
        // At the largest text sizes the label goes below the entry instead of squeezing it.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: StandardSpacing.xs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: StandardSpacing.s))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(StandardFont.callout)
                    .foregroundStyle(entry.blocksTime ? StandardColor.textPrimary : StandardColor.textSecondary)
                    .strikethrough(entry.ignored != nil, color: StandardColor.textTertiary)
                Text(entryDetail(entry))
                    .font(StandardFont.caption).foregroundStyle(StandardColor.textSecondary)
            }
            .accessibilityElement(children: .combine)
            .frame(maxWidth: .infinity, alignment: .leading)
            categoryMenu(entry)
        }
        .padding(.vertical, StandardSpacing.xxs)
    }

    private func entryDetail(_ entry: AvailabilityEntry) -> String {
        var parts = [entry.isAllDay ? "All day" : DayText.timeRange(entry.start, entry.end)]
        if let calendar = entry.calendarName, !calendar.isEmpty { parts.append(calendar) }
        if entry.ignored == .freeDay { parts.append("not on a free day") }
        return parts.joined(separator: " · ")
    }

    private func categoryMenu(_ entry: AvailabilityEntry) -> some View {
        Menu {
            Section("Entries called “\(entry.title)”") {
                ForEach(TimeCategory.allCases, id: \.self) { category in
                    Button { setRule(.title, entry.title, category) } label: { Label(category.title, systemImage: category.symbol) }
                }
            }
            if let calendarName = entry.calendarName, !calendarName.isEmpty {
                Section("Everything in “\(calendarName)”") {
                    ForEach(TimeCategory.allCases, id: \.self) { category in
                        Button { setRule(.calendar, calendarName, category) } label: { Label(category.title, systemImage: category.symbol) }
                    }
                }
            }
        } label: {
            Label(entry.category.chipTitle, systemImage: entry.category.symbol)
                .font(StandardFont.caption)
                .foregroundStyle(StandardColor.textPrimary)
                .padding(.horizontal, StandardSpacing.s)
                .frame(minHeight: 44)
                .background(StandardColor.surfaceElevated, in: Capsule())
                .overlay(Capsule().strokeBorder(StandardColor.separator))
        }
        .accessibilityLabel("\(entry.title) counts as \(entry.category.title)")
        .accessibilityHint("Choose what entries like this mean")
    }

    private func setRule(_ match: AvailabilityRule.Match, _ value: String, _ category: TimeCategory) {
        perform($error) {
            try app.preferences.updatePlanning { try $0.setRule(match: match, value: value, category: category, origin: .user, now: Date()) }
            Haptics.selection()
        }
    }

    // MARK: Free time

    private func freeTime(_ day: DayAvailability) -> some View {
        VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Free time")
            StandardCard(padding: StandardSpacing.s) {
                if day.free.isEmpty {
                    Text(showsTomorrow ? "No free time tomorrow." : "No free time left today.")
                        .font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary).padding(StandardSpacing.xs)
                } else {
                    FlowLayout(spacing: StandardSpacing.xs) {
                        ForEach(day.free, id: \.start) { slot in
                            TagChip("\(DayText.timeRange(slot.start, slot.end)) · \(ActivityIdea.duration(Int(slot.duration / 60)))")
                        }
                    }
                    .padding(StandardSpacing.xxs)
                }
            }
        }
    }

    // MARK: Suggestions

    private func suggestions(_ outlook: DayOutlook, now: Date) -> some View {
        let items = (outlook.suggestions ?? []).filter { $0.interval.end > now }
        return VStack(alignment: .leading, spacing: StandardSpacing.s) {
            SectionHeader("Suggestions")
            StandardCard(padding: StandardSpacing.s) {
                if items.isEmpty {
                    Text("Nothing to suggest right now.")
                        .font(StandardFont.callout).foregroundStyle(StandardColor.textSecondary).padding(StandardSpacing.xs)
                } else {
                    DaySuggestionList(suggestions: items)
                }
            }
        }
    }
}
