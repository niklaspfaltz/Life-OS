import Foundation
import Testing
@testable import StandardCore

private func entry(_ title: String, _ start: Date, _ end: Date, allDay: Bool = false, calendar: String? = nil,
                   recurring: Bool = false, free: Bool? = nil, id: String? = nil) -> AgendaEvent {
    AgendaEvent(id: id ?? title, title: title, start: start, end: end, isAllDay: allDay, calendarName: calendar, source: .apple,
                isRecurring: recurring, showsAsFree: free)
}

/// An all-day entry on 2026-06-<day> (Wednesday 10 June 2026 is a workday).
private func allDay(_ title: String, _ day: Int, days: Int = 1, calendar: String? = nil, recurring: Bool = false) -> AgendaEvent {
    entry(title, date(2026, 6, day), date(2026, 6, day + days), allDay: true, calendar: calendar, recurring: recurring)
}

private func timed(_ title: String, _ day: Int, _ from: Int, _ to: Int, calendar: String? = nil, recurring: Bool = false,
                   free: Bool? = nil) -> AgendaEvent {
    entry(title, date(2026, 6, day, from), date(2026, 6, day, to), calendar: calendar, recurring: recurring, free: free)
}

@Suite struct EventClassifierTests {
    func category(_ event: AgendaEvent, rules: [AvailabilityRule] = []) -> TimeCategory {
        EventClassifier.classify(event, rules: rules).category
    }

    @Test func titlesSayWhatAnEntryMeans() {
        #expect(category(timed("Arbeit", 10, 9, 17)) == .work)
        #expect(category(timed("Frühschicht", 10, 6, 14)) == .work)
        #expect(category(timed("Nachtdienst Station 3", 10, 21, 23)) == .work)
        #expect(category(timed("Mathe Klausur", 10, 8, 10)) == .school)
        #expect(category(timed("Vorlesung Statistik", 10, 10, 12)) == .school)
        #expect(category(allDay("Sommerferien", 10)) == .vacation)
        #expect(category(allDay("Urlaubstag", 10)) == .vacation)
        #expect(category(allDay("Brückentag", 10)) == .vacation)
        #expect(category(allDay("Geburtstag Mama", 10)) == .flexible)
        // A birthday at work is still a birthday, not work: the longer keyword wins.
        #expect(category(allDay("Geburtstag Arbeitskollege", 10)) == .flexible)
        // Unknown entries: timed ones block time, all-day ones do not.
        #expect(category(timed("Zahnarzt", 10, 14, 15)) == .appointment)
        #expect(category(allDay("Projektwoche", 10)) == .flexible)
        #expect(EventClassifier.classify(timed("Zahnarzt", 10, 14, 15), rules: []).source == .standard)
    }

    @Test func wordsThatOnlyLookLikeKeywordsDoNotCount() {
        #expect(category(timed("Dienstag Zahnarzt", 10, 14, 15)) == .appointment)
        #expect(category(timed("Gottesdienst", 10, 10, 11)) == .appointment)
        #expect(category(timed("Physio Schulter", 10, 10, 11)) == .appointment)
        // Holidays, time off and birthdays only count as all-day entries: these are things to attend.
        #expect(category(timed("Feriencamp", 10, 9, 16)) == .appointment)
        #expect(category(timed("Birthday party", 10, 19, 23)) == .appointment)
    }

    @Test func holidayCalendarsAndCalendarNames() {
        #expect(category(allDay("Weihnachten", 10, calendar: "Feiertage in Deutschland")) == .holiday)
        #expect(category(allDay("Christmas Day", 10, calendar: "Holidays in United States")) == .holiday)
        // Observances in holiday calendars are ordinary days.
        #expect(category(allDay("Valentinstag", 10, calendar: "Feiertage in Deutschland")) == .flexible)
        #expect(category(allDay("Beginn der Sommerzeit", 10, calendar: "Feiertage in Deutschland")) == .flexible)
        #expect(category(allDay("Mother's Day", 10, calendar: "US Holidays")) == .flexible)
        // Everything in a calendar named like work is work, unless the title says otherwise.
        let call = EventClassifier.classify(timed("Team call", 10, 9, 10, calendar: "Arbeit"), rules: [])
        #expect(call.category == .work && call.source == .calendarName)
        #expect(category(allDay("Urlaub", 10, calendar: "Arbeit")) == .vacation)
    }

    @Test func entriesMarkedFreeDoNotBlockTime() {
        let lunch = EventClassifier.classify(timed("Lunch", 10, 12, 13, free: true), rules: [])
        #expect(lunch.category == .flexible && lunch.source == .markedFree)
        #expect(category(timed("Lunch", 10, 12, 13, free: false)) == .appointment)
        // All-day entries are "free" in Apple Calendar unless changed, so it says nothing there.
        var school = allDay("Schule", 10)
        school.showsAsFree = true
        #expect(category(school) == .school)
    }

    @Test func rulesBeatGuessesAndTheUserBeatsClaude() {
        let now = date(2026, 6, 1)
        let claude = AvailabilityRule(match: .title, value: "Mathe", category: .school, origin: .claude, createdAt: now)
        let user = AvailabilityRule(match: .title, value: "MATHE", category: .flexible, origin: .user, createdAt: now)
        let event = timed("Mathe Nachhilfe", 10, 15, 16)
        #expect(category(event, rules: [claude]) == .school)
        #expect(EventClassifier.classify(event, rules: [claude]).source == .claudeRule)
        #expect(category(event, rules: [claude, user]) == .flexible)
        #expect(EventClassifier.classify(event, rules: [claude, user]).ruleID == user.id)

        // A title rule beats a calendar rule; a longer value beats a shorter one; case and accents do not matter.
        let calendarRule = AvailabilityRule(match: .calendar, value: "dienstplan", category: .work, origin: .user, createdAt: now)
        let titleRule = AvailabilityRule(match: .title, value: "frei", category: .vacation, origin: .user, createdAt: now)
        #expect(category(timed("Frei", 10, 0, 23, calendar: "Dienstplan"), rules: [calendarRule, titleRule]) == .vacation)
        #expect(category(timed("Spätdienst", 10, 14, 22, calendar: "Dienstplan"), rules: [calendarRule, titleRule]) == .work)
        let short = AvailabilityRule(match: .title, value: "Kurs", category: .appointment, origin: .user, createdAt: now)
        let long = AvailabilityRule(match: .title, value: "Kurs Büro", category: .work, origin: .user, createdAt: now)
        #expect(category(timed("kurs buro", 10, 9, 10), rules: [short, long]) == .work)
        #expect(!AvailabilityRule(match: .calendar, value: "Arbeit", category: .work, origin: .user, createdAt: now)
            .matches(title: "Arbeit", calendarName: nil))
    }
}

@Suite struct PlanningProfileTests {
    let now = date(2026, 6, 10, 8)

    @Test func rulesAreOnePerTitleOrCalendarAndClaudeCannotOverruleTheUser() throws {
        var profile = PlanningProfile()
        let first = try profile.setRule(match: .title, value: " Training ", category: .appointment, origin: .claude, now: now)
        #expect(first.value == "Training")
        let changed = try profile.setRule(match: .title, value: "training", category: .flexible, origin: .claude, now: now)
        #expect(profile.rules.count == 1 && changed.id == first.id && profile.rules[0].category == .flexible)

        // The user takes the rule over; Claude can no longer change it.
        try profile.setRule(match: .title, value: "TRAINING", category: .work, origin: .user, now: now)
        #expect(profile.rules.count == 1 && profile.rules[0].origin == .user)
        #expect(throws: PlanningError.self) {
            try profile.setRule(match: .title, value: "Training", category: .vacation, origin: .claude, now: now)
        }
        #expect(profile.rules[0].category == .work)
        // The same value for a calendar is a different rule.
        try profile.setRule(match: .calendar, value: "Training", category: .work, origin: .claude, now: now)
        #expect(profile.rules.count == 2)

        #expect(throws: PlanningError.self) { try profile.setRule(match: .title, value: "  ", category: .work, origin: .user, now: now) }
        #expect(throws: PlanningError.self) {
            try profile.setRule(match: .title, value: String(repeating: "x", count: 81), category: .work, origin: .user, now: now)
        }
        profile.removeRule(first.id)
        #expect(profile.rules.map(\.match) == [.calendar])
    }

    @Test func ownIdeasAreCheckedLikeEverythingElse() throws {
        var profile = PlanningProfile()
        let idea = try profile.addIdea(title: " Climbing ", minutes: 90, category: .movement, times: [.evening, .morning, .evening],
                                       origin: .claude, id: "idea-1")
        #expect(idea.title == "Climbing" && idea.times == [.morning, .evening] && idea.symbol == "figure.walk")
        #expect(profile.idea("idea-1") == idea)
        #expect(throws: PlanningError.self) { try profile.addIdea(title: "climbing", minutes: 30, category: .movement, origin: .user) }
        #expect(throws: PlanningError.self) { try profile.addIdea(title: "go for a RUN", minutes: 30, category: .movement, origin: .user) }
        #expect(throws: PlanningError.self) { try profile.addIdea(title: "", minutes: 30, category: .movement, origin: .user) }
        #expect(throws: PlanningError.self) { try profile.addIdea(title: "Nap", minutes: 4, category: .rest, origin: .user) }
        #expect(throws: PlanningError.self) { try profile.addIdea(title: "Long", minutes: 481, category: .rest, origin: .user) }
        #expect(throws: PlanningError.self) {
            try profile.addIdea(title: String(repeating: "a", count: 61), minutes: 30, category: .rest, origin: .user)
        }

        profile.markNotInterested("idea-1")
        profile.markNotInterested("run")
        profile.notePlanned("idea-1")
        #expect(profile.dislikedIdeas.map(\.id) == ["run", "idea-1"])
        profile.removeIdea("idea-1")
        #expect(profile.customIdeas.isEmpty && profile.notInterested == ["run"] && profile.planned.isEmpty)
        profile.restoreInterest("run")
        #expect(profile.notInterested.isEmpty)
    }

    @Test func skipsLastOneDay() {
        var profile = PlanningProfile()
        profile.skip("activity:run", on: "2026-06-09")
        profile.skip("task:A", on: "2026-06-10")
        #expect(profile.isSkipped("task:A", on: "2026-06-10"))
        #expect(!profile.isSkipped("task:A", on: "2026-06-11"))
        // Skips of earlier days are dropped once a new day starts.
        #expect(profile.notToday == ["task:A": "2026-06-10"])
    }

    @Test func decodingKeepsWhatItUnderstands() throws {
        let json = """
        {"rules": [
            {"id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "match": "title", "value": "Schicht", "category": "work",
             "origin": "user", "createdAt": 0},
            {"id": "6F9619FF-8B86-D011-B42D-00C04FC964F0", "match": "title", "value": "x", "category": "sabbatical",
             "origin": "user", "createdAt": 0}],
         "activeHours": {"startMinutes": 600, "endMinutes": 300},
         "somethingNew": true}
        """
        let profile = try JSONDecoder().decode(PlanningProfile.self, from: Data(json.utf8))
        #expect(profile.rules.map(\.value) == ["Schicht"])
        #expect(profile.activeHours == ActiveHours(startMinutes: 600, endMinutes: 660))
        #expect(profile.morningPlanner && profile.suggestTasks && profile.morningPlannerUntil == 12 * 60)

        var full = PlanningProfile(notInterested: ["run"], planned: ["walk": 2], activeHours: ActiveHours(startMinutes: 360, endMinutes: 1320),
                                   morningPlanner: false, morningPlannerUntil: 600, suggestTasks: false)
        try full.addIdea(title: "Climbing", minutes: 90, category: .movement, origin: .user, id: "idea-1")
        try full.setRule(match: .calendar, value: "Uni", category: .school, origin: .user, now: now)
        let again = try JSONDecoder().decode(PlanningProfile.self, from: try JSONEncoder().encode(full))
        #expect(again == full)
        #expect(try JSONDecoder().decode(PlanningProfile.self, from: Data("{}".utf8)) == PlanningProfile())
    }

    @Test func builtInIdeasAreWellFormed() {
        let ids = ActivityIdea.builtIn.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(ActivityIdea.builtIn.count >= 30)
        for idea in ActivityIdea.builtIn {
            #expect(ActivityIdea.minutesRange.contains(idea.minutes), "\(idea.id)")
            #expect(idea.title.count <= ActivityIdea.titleLimit, "\(idea.id)")
            #expect(idea.weekdays.map { $0.allSatisfy((1...7).contains) } ?? true, "\(idea.id)")
        }
        // Every category has ideas, so suggestions can vary.
        #expect(Set(ActivityIdea.builtIn.map(\.category)) == Set(ActivityIdea.Category.allCases))
        #expect(ActivityIdea.duration(45) == "45 min" && ActivityIdea.duration(120) == "2 h" && ActivityIdea.duration(90) == "1 h 30 min")
    }
}

@Suite struct DayAvailabilityTests {
    let wednesday = date(2026, 6, 10)

    @Test func aWorkdayHasFreeTimeAroundWork() {
        let events = [timed("Arbeit", 10, 9, 17, recurring: true), timed("Zahnarzt", 10, 18, 19), timed("Other day", 11, 9, 10)]
        let day = AvailabilityCalculator.day(wednesday, events: events, rules: [], calendar: testCalendar)
        #expect(day.kind == .workday)
        #expect(day.entries.map(\.title) == ["Arbeit", "Zahnarzt"])
        #expect(day.free == [interval(date(2026, 6, 10, 7), date(2026, 6, 10, 9)), interval(date(2026, 6, 10, 17), date(2026, 6, 10, 18)),
                             interval(date(2026, 6, 10, 19), date(2026, 6, 10, 22))])
        #expect(day.freeMinutes == 360 && day.longestFreeMinutes == 180 && !day.isFreeDay)
    }

    @Test func holidaysFreeTheDayFromRecurringWorkAndSchool() {
        let events = [
            allDay("Sommerferien", 8, days: 14),
            timed("Schule", 10, 8, 13, recurring: true),
            timed("Nachhilfe geben (Job)", 10, 15, 16),
            timed("Kino", 10, 20, 22),
        ]
        let day = AvailabilityCalculator.day(wednesday, events: events, rules: [], calendar: testCalendar)
        #expect(day.kind == .vacation && day.isFreeDay && day.freeBecause == "Sommerferien")
        let school = day.entries.first { $0.title == "Schule" }!
        #expect(school.ignored == .freeDay && !school.blocksTime)
        // A one-off job entry still happens.
        #expect(day.entries.first { $0.title.hasPrefix("Nachhilfe") }!.blocksTime)
        #expect(day.free == [interval(date(2026, 6, 10, 7), date(2026, 6, 10, 15)), interval(date(2026, 6, 10, 16), date(2026, 6, 10, 20))])

        let holiday = AvailabilityCalculator.day(wednesday, events: [allDay("Fronleichnam", 10, calendar: "Feiertage"),
                                                                     timed("Arbeit", 10, 9, 17, recurring: true)],
                                                 rules: [], calendar: testCalendar)
        #expect(holiday.kind == .holiday && holiday.freeMinutes == 15 * 60)
    }

    @Test func allDayObligationsTakeTheWholeDay() {
        let day = AvailabilityCalculator.day(wednesday, events: [allDay("Schule", 10), allDay("Geburtstag Tom", 10)], rules: [],
                                             calendar: testCalendar)
        #expect(day.kind == .schoolday && day.free.isEmpty && day.busy == [interval(date(2026, 6, 10, 7), date(2026, 6, 10, 22))])
        // The birthday is listed but does not block time.
        #expect(day.entries.map(\.title) == ["Geburtstag Tom", "Schule"])
        #expect(day.entries.map(\.category) == [.flexible, .school])
    }

    @Test func weekendsOpenDaysAndEntriesOnTheEdges() {
        #expect(AvailabilityCalculator.day(date(2026, 6, 13), events: [], rules: [], calendar: testCalendar).kind == .weekend)
        let open = AvailabilityCalculator.day(wednesday, events: [allDay("Yesterday", 9), timed("Late", 9, 22, 23)], rules: [],
                                              calendar: testCalendar)
        #expect(open.kind == .open && open.entries.isEmpty && open.freeMinutes == 15 * 60)
    }

    @Test func todayStartsNowAndPlannedTimeIsBusy() {
        let plan = [interval(date(2026, 6, 10, 12), date(2026, 6, 10, 13))]
        let day = AvailabilityCalculator.day(wednesday, events: [], extraBusy: plan, rules: [],
                                             activeHours: ActiveHours(startMinutes: 8 * 60, endMinutes: 20 * 60),
                                             now: date(2026, 6, 10, 10, 3), calendar: testCalendar)
        #expect(day.free == [interval(date(2026, 6, 10, 10, 5), date(2026, 6, 10, 12)), interval(date(2026, 6, 10, 13), date(2026, 6, 10, 20))])
        let late = AvailabilityCalculator.day(wednesday, events: [], rules: [], now: date(2026, 6, 10, 21, 50), calendar: testCalendar)
        #expect(late.free.isEmpty)
        let tomorrow = AvailabilityCalculator.day(date(2026, 6, 11), events: [], rules: [], now: date(2026, 6, 10, 21), calendar: testCalendar)
        #expect(tomorrow.freeMinutes == 15 * 60)
    }

    @Test func activeHoursStayValid() {
        #expect(ActiveHours(startMinutes: -5, endMinutes: 30) == ActiveHours(startMinutes: 0, endMinutes: 60))
        #expect(ActiveHours(startMinutes: 23 * 60 + 30, endMinutes: 2000) == ActiveHours(startMinutes: 23 * 60, endMinutes: 24 * 60))
        #expect(ActiveHours.clock(7 * 60 + 5) == "07:05")
    }
}

@Suite struct DaySuggestionTests {
    let wednesday = date(2026, 6, 10)
    let saturday = date(2026, 6, 13)

    func free(_ day: Date, events: [AgendaEvent] = []) -> DayAvailability {
        AvailabilityCalculator.day(day, events: events, rules: [], calendar: testCalendar)
    }

    func checkPlacement(_ suggestions: [DaySuggestion], in availability: DayAvailability) {
        for (index, s) in suggestions.enumerated() {
            #expect(availability.free.contains { $0.start <= s.interval.start && s.interval.end <= $0.end }, "\(s.id) is in free time")
            if index > 0 {
                let previous = suggestions[index - 1]
                #expect(previous.interval.start <= s.interval.start)
                #expect(previous.interval.end.addingTimeInterval(10 * 60) <= s.interval.start, "\(previous.id) and \(s.id) overlap")
            }
        }
    }

    @Test func urgentTasksComeFirstAndUnimportantOnesStayOut() {
        let overdue = TaskSnapshot(title: "Tax return", priority: .high, dueDate: date(2026, 6, 8), estimatedMinutes: 60)
        let today = TaskSnapshot(title: "Call landlord", dueDate: date(2026, 6, 10))
        let someday = TaskSnapshot(title: "Sort photos", priority: .low)
        let medium = TaskSnapshot(title: "Buy gift", priority: .medium)
        let done = TaskSnapshot(title: "Done", priority: .high, dueDate: date(2026, 6, 10), isCompleted: true)
        let scheduled = TaskSnapshot(title: "Scheduled", priority: .high, scheduledStart: date(2026, 6, 10, 15))
        // 3 h 30 min free: room for two tasks.
        let availability = free(wednesday, events: [entry("Arbeit", date(2026, 6, 10, 8, 30), date(2026, 6, 10, 20))])
        let suggestions = DaySuggestionEngine.suggest(for: availability, tasks: [someday, medium, done, scheduled, today, overdue],
                                                      profile: PlanningProfile(), calendar: testCalendar)
        let tasks = suggestions.filter { $0.kind == .task }
        #expect(tasks.map(\.title) == ["Tax return", "Call landlord"])
        #expect(tasks[0].reason == "Overdue · High priority" && tasks[0].minutes == 60)
        #expect(tasks[0].interval.start == date(2026, 6, 10, 7))
        checkPlacement(suggestions, in: availability)

        // Six hours free: room for a third task. Planned tasks and switched-off task suggestions stay out.
        let longer = DaySuggestionEngine.suggest(for: free(wednesday, events: [timed("Arbeit", 10, 9, 13)]),
                                                 tasks: [someday, medium, today, overdue], profile: PlanningProfile(), calendar: testCalendar)
        #expect(longer.filter { $0.kind == .task }.map(\.title) == ["Tax return", "Call landlord", "Buy gift"])
        let planned = DaySuggestionEngine.suggest(for: availability, tasks: [today, overdue], plannedTaskIDs: [overdue.id],
                                                  profile: PlanningProfile(), calendar: testCalendar)
        #expect(planned.filter { $0.kind == .task }.map(\.title) == ["Call landlord"])
        let off = DaySuggestionEngine.suggest(for: availability, tasks: [today, overdue],
                                              profile: PlanningProfile(suggestTasks: false), calendar: testCalendar)
        #expect(!off.contains { $0.kind == .task })
    }

    @Test func freeDaysStartLaterAndLeaveSmallTasksAlone() {
        let urgent = TaskSnapshot(title: "Pay rent", dueDate: date(2026, 6, 13))
        let medium = TaskSnapshot(title: "Buy gift", priority: .medium)
        let suggestions = DaySuggestionEngine.suggest(for: free(saturday), tasks: [urgent, medium], profile: PlanningProfile(),
                                                      calendar: testCalendar)
        let tasks = suggestions.filter { $0.kind == .task }
        #expect(tasks.map(\.title) == ["Pay rent"])
        #expect(tasks[0].interval.start == date(2026, 6, 13, 10))
    }

    @Test func customHabitDurationSurvivesRelaunchAndReservesTheCalendarInterval() throws {
        let habit = HabitSnapshot(name: "Stretch", routine: .morning, createdAt: date(2026, 1, 1))
        var profile = try JSONDecoder().decode(PlanningProfile.self, from: Data("{}".utf8))
        #expect(profile.minutes(forHabit: habit.id) == 15)
        profile.habitMinutes[habit.id.uuidString] = 35
        let loaded = try JSONDecoder().decode(PlanningProfile.self, from: JSONEncoder().encode(profile))
        let ideas = DaySuggestionEngine.suggest(for: free(wednesday, events: []), habits: [habit],
                                                profile: loaded, calendar: testCalendar)
        let idea = try #require(ideas.first { $0.kind == .habit })
        #expect(idea.interval.duration == 35 * 60)
    }

    @Test func habitsDueTodayAreSuggestedAtTheirTime() {
        let morning = HabitSnapshot(name: "Stretch", routine: .morning, createdAt: date(2026, 1, 1))
        let doneToday = HabitSnapshot(name: "Water", createdAt: date(2026, 1, 1), completionDays: [date(2026, 6, 10, 8)])
        let weekend = HabitSnapshot(name: "Long walk", schedule: .weekdays([1, 7]), createdAt: date(2026, 1, 1))
        let streak = HabitSnapshot(name: "Read", routine: .evening, createdAt: date(2026, 1, 1),
                                   completionDays: [date(2026, 6, 7), date(2026, 6, 8), date(2026, 6, 9)])
        let availability = free(wednesday, events: [timed("Arbeit", 10, 7, 9)])
        let habits = DaySuggestionEngine.suggest(for: availability, habits: [morning, doneToday, weekend, streak],
                                                 profile: PlanningProfile(), calendar: testCalendar).filter { $0.kind == .habit }
        #expect(habits.map(\.title) == ["Stretch", "Read"])
        #expect(habits[0].interval.start == date(2026, 6, 10, 9))
        #expect(habits[1].interval.start == date(2026, 6, 10, 18) && habits[1].reason == "Keeps your streak of 3 days going")
    }

    @Test func oneGoalWithTheNearestDeadline() {
        let later = GoalSnapshot(title: "Marathon", deadline: date(2026, 10, 1), createdAt: date(2026, 1, 1))
        let soon = GoalSnapshot(title: "Finish thesis", deadline: date(2026, 6, 20), createdAt: date(2026, 1, 1))
        let past = GoalSnapshot(title: "Old", deadline: date(2026, 5, 1), createdAt: date(2026, 1, 1))
        let goals = DaySuggestionEngine.suggest(for: free(wednesday), goals: [later, past, soon], profile: PlanningProfile(),
                                                calendar: testCalendar).filter { $0.kind == .goal }
        #expect(goals.map(\.title) == ["Work on “Finish thesis”"] && goals[0].reason == "Deadline in 10 days")
        // Not on a day with less than an hour of free time.
        let busy = free(wednesday, events: [entry("Arbeit", date(2026, 6, 10, 7), date(2026, 6, 10, 21, 15))])
        #expect(DaySuggestionEngine.suggest(for: busy, goals: [soon], profile: PlanningProfile(), calendar: testCalendar)
            .allSatisfy { $0.kind != .goal })
    }

    @Test func ideasRespectTheUsersChoices() {
        var profile = PlanningProfile()
        let availability = free(wednesday, events: [timed("Arbeit", 10, 9, 17)])
        let first = DaySuggestionEngine.suggest(for: availability, profile: profile, calendar: testCalendar)
        #expect(first == DaySuggestionEngine.suggest(for: availability, profile: profile, calendar: testCalendar))
        let ideas = first.filter { $0.kind == .activity }
        #expect((1...3).contains(ideas.count))
        #expect(Set(ideas.compactMap(\.category)).count == ideas.count)
        checkPlacement(first, in: availability)
        for suggestion in ideas {
            let idea = profile.idea(suggestion.refID)!
            #expect(!idea.freeDaysOnly)
            let minute = DayMath.minutesSinceMidnight(suggestion.interval.start, calendar: testCalendar)
            #expect(idea.times.isEmpty || idea.times.contains { $0.range.contains(minute) }, "\(idea.id) at \(minute)")
        }

        // "Not interested" and "not today" take an idea out; planned ideas come back more often.
        let gone = ideas[0].refID
        profile.markNotInterested(gone)
        profile.skip(ideas.last!.id, on: "2026-06-10")
        let second = DaySuggestionEngine.suggest(for: availability, profile: profile, calendar: testCalendar)
        #expect(!second.contains { $0.refID == gone || $0.id == ideas.last!.id })
        let tomorrow = DaySuggestionEngine.suggest(for: free(date(2026, 6, 11)), profile: profile, calendar: testCalendar)
        #expect(!tomorrow.contains { $0.refID == gone })

        var fan = PlanningProfile()
        for _ in 0..<4 { fan.notePlanned("journal") }
        let liked = DaySuggestionEngine.suggest(for: availability, profile: fan, calendar: testCalendar)
        #expect(liked.contains { $0.refID == "journal" && $0.reason == "You often plan this" })
    }

    @Test func freeDaysAndWeekdaysOpenUpBiggerIdeas() throws {
        var everyDay = Set<String>()
        var freeDayOnly = Set<String>()
        for day in 7...20 {
            let availability = free(date(2026, 6, day))
            for s in DaySuggestionEngine.suggest(for: availability, profile: PlanningProfile(), calendar: testCalendar) where s.kind == .activity {
                let idea = ActivityIdea.builtIn.first { $0.id == s.refID }!
                if idea.freeDaysOnly { #expect(availability.isFreeDay, "\(idea.id) on a workday") }
                if idea.id == "plan-week" { #expect(testCalendar.component(.weekday, from: availability.day) == 1) }
                if idea.freeDaysOnly { freeDayOnly.insert(idea.id) } else { everyDay.insert(idea.id) }
            }
        }
        // The rotation brings different ideas on different days.
        #expect(everyDay.count >= 8)
        #expect(!freeDayOnly.isEmpty)

        var profile = PlanningProfile()
        try profile.addIdea(title: "Climbing gym", minutes: 90, category: .movement, times: [.evening], origin: .user, id: "idea-climb")
        let own = DaySuggestionEngine.suggest(for: free(wednesday, events: [timed("Arbeit", 10, 9, 17)]), profile: profile, calendar: testCalendar)
        #expect(own.contains { $0.refID == "idea-climb" && $0.reason == "One of your ideas" })
    }

    @Test func noFreeTimeNoSuggestions() {
        let full = free(wednesday, events: [allDay("Arbeit", 10)])
        let task = TaskSnapshot(title: "Urgent", priority: .high, dueDate: date(2026, 6, 10))
        #expect(DaySuggestionEngine.suggest(for: full, tasks: [task], profile: PlanningProfile(), calendar: testCalendar).isEmpty)
    }

    @Test func stableHash() {
        #expect(DaySuggestionEngine.fnv1a("") == 0x811C_9DC5)
        #expect(DaySuggestionEngine.fnv1a("a") == 0xE40C_292C)
    }
}

@Suite struct DayPlanningClaudeTests {
    let builder = BridgePayloadBuilder(calendar: testCalendar)

    @Test func catalogOffersExactlyTheCategories() throws {
        let catalog = try ToolCatalog.bundled()
        let rule = try #require(catalog.tool(named: "set_availability_rule")?.inputSchema["properties"])
        let idea = try #require(catalog.tool(named: "add_activity_idea")?.inputSchema["properties"])
        #expect(rule["category"]?["enum"]?.arrayValue?.compactMap(\.stringValue) == TimeCategory.allCases.map(\.rawValue))
        #expect(rule["match"]?["enum"]?.arrayValue?.compactMap(\.stringValue) == AvailabilityRule.Match.allCases.map(\.rawValue))
        #expect(rule["value"]?["maxLength"]?.intValue == AvailabilityRule.maxValueLength)
        #expect(idea["category"]?["enum"]?.arrayValue?.compactMap(\.stringValue) == ActivityIdea.Category.allCases.map(\.rawValue))
        #expect(idea["times"]?["items"]?["enum"]?.arrayValue?.compactMap(\.stringValue) == ActivityIdea.TimeOfDay.allCases.map(\.rawValue))
        #expect(idea["title"]?["maxLength"]?.intValue == ActivityIdea.titleLimit)
        #expect(idea["minutes"]?["minimum"]?.intValue == ActivityIdea.minutesRange.lowerBound)
        #expect(idea["minutes"]?["maximum"]?.intValue == ActivityIdea.minutesRange.upperBound)
        #expect(catalog.tool(named: "get_day_context")?.access == .read)
    }

    @Test func claudeClassifiesAndAddsIdeasWithoutAskingButOnlyWithAccess() throws {
        let authorizer = ToolAuthorizer(catalog: try ToolCatalog.bundled())
        var permissions = ClaudePermissions.default
        permissions.externalAccessEnabled = true
        let rule: [String: JSONValue] = ["match": "title", "value": "Schicht", "category": "work"]
        #expect(authorizer.authorize(toolName: "set_availability_rule", arguments: rule, permissions: permissions) == .execute)
        #expect(authorizer.authorize(toolName: "add_activity_idea", arguments: ["title": "Climbing", "minutes": 90, "category": "movement"],
                                     permissions: permissions) == .execute)
        #expect(authorizer.authorize(toolName: "get_day_context", arguments: ["days": 3], permissions: permissions) == .execute)
        #expect(!authorizer.authorize(toolName: "set_availability_rule", arguments: ["match": "title", "value": "x", "category": "sabbatical"],
                                      permissions: permissions).isAllowed)
        #expect(!authorizer.authorize(toolName: "add_activity_idea", arguments: ["title": "x", "minutes": 600, "category": "movement"],
                                      permissions: permissions).isAllowed)
        #expect(!authorizer.authorize(toolName: "get_day_context", arguments: ["days": 15], permissions: permissions).isAllowed)
        permissions.setLevel(.readOnly, for: .planner)
        #expect(!authorizer.authorize(toolName: "set_availability_rule", arguments: rule, permissions: permissions).isAllowed)
        #expect(authorizer.authorize(toolName: "get_day_context", arguments: [:], permissions: permissions) == .execute)
    }

    @Test func parsesTheWrites() throws {
        func parse(_ tool: String, _ arguments: [String: JSONValue]) throws -> ToolWrite {
            try ToolWriteParser.parse(toolName: tool, arguments: arguments, calendar: testCalendar)
        }
        let rule = try parse("set_availability_rule", ["match": "calendar", "value": " Schulferien ", "category": "vacation"])
        #expect(rule == .setAvailabilityRule(AvailabilityRuleDraft(match: .calendar, value: "Schulferien", category: .vacation)))
        #expect(rule.summary(calendar: testCalendar) == "Calendar “Schulferien”: holidays or time off")
        #expect(rule.targetID == nil)
        let idea = try parse("add_activity_idea", ["title": "Climbing", "minutes": 90, "category": "movement",
                                                   "times": ["evening", "morning", "evening"], "freeDaysOnly": true])
        #expect(idea == .addActivityIdea(ActivityIdeaDraft(title: "Climbing", minutes: 90, category: .movement, times: [.evening, .morning],
                                                           freeDaysOnly: true)))
        #expect(idea.summary(calendar: testCalendar) == "Add idea “Climbing” (1 h 30 min)")
        #expect(throws: ToolWriteError.self) { try parse("set_availability_rule", ["match": "title", "value": "  ", "category": "work"]) }
        #expect(throws: ToolWriteError.self) { try parse("set_availability_rule", ["match": "location", "value": "x", "category": "work"]) }
        #expect(throws: ToolWriteError.self) { try parse("add_activity_idea", ["title": "x", "minutes": 4, "category": "rest"]) }
        #expect(throws: ToolWriteError.self) { try parse("add_activity_idea", ["title": "x", "minutes": 30, "category": "rest", "times": ["night"]]) }
    }

    @Test func dayRecordsShareTitlesOnlyWithCalendarAccess() throws {
        let events = [allDay("Sommerferien", 10, days: 3), timed("Schule", 10, 8, 13, recurring: true), timed("Kino", 10, 20, 22)]
        let day = AvailabilityCalculator.day(date(2026, 6, 10), events: events, rules: [], calendar: testCalendar)
        let suggestions = DaySuggestionEngine.suggest(for: day, profile: PlanningProfile(), calendar: testCalendar)
        let record = builder.dayContext(day, suggestions: suggestions, includeTitles: true, activeHours: .standard, updatedAt: date(2026, 6, 10))
        #expect(record.module == .planner && record.kind == .dayContext && record.id == "2026-06-10")
        #expect(record.payload["weekday"] == "Wednesday" && record.payload["kind"] == "vacation" && record.payload["isFreeDay"] == true)
        #expect(record.payload["freeBecause"] == "Sommerferien")
        #expect(record.payload["activeHours"] == ["start": "07:00", "end": "22:00"])
        let school = try #require(record.payload["entries"]?.arrayValue?.first { $0["title"] == "Schule" })
        #expect(school["category"] == "school" && school["classifiedBy"] == "keyword" && school["blocksTime"] == false)
        #expect(school["ignoredBecause"] == "freeDay" && school["start"] == "2026-06-10T08:00:00+02:00")
        #expect(record.payload["free"]?.arrayValue?.first == ["start": "2026-06-10T07:00:00+02:00", "end": "2026-06-10T20:00:00+02:00", "minutes": 780])
        #expect(record.payload["freeMinutes"] == 780)
        let first = try #require(record.payload["suggestions"]?.arrayValue?.first)
        #expect(first["id"]?.stringValue == suggestions[0].id && first["minutes"]?.intValue == suggestions[0].minutes)

        // Real ids are UUIDs or hashes; here they would repeat the titles.
        let anonymous = AvailabilityCalculator.day(date(2026, 6, 10), events: events.enumerated().map { index, event in
            var copy = event
            copy.id = "e\(index)"
            return copy
        }, rules: [], calendar: testCalendar)
        let private_ = builder.dayContext(anonymous, suggestions: nil, includeTitles: false, activeHours: .standard, updatedAt: date(2026, 6, 10))
        let text = private_.payload.jsonString()
        #expect(!text.contains("Schule") && !text.contains("Sommerferien") && !text.contains("Kino"))
        #expect(private_.payload["suggestions"] == nil)
        #expect(private_.payload["entries"]?.arrayValue?.count == 3)
    }

    @Test func profileRecordAndTheReadTool() throws {
        var profile = PlanningProfile()
        try profile.setRule(match: .title, value: "Schicht", category: .work, origin: .claude, now: date(2026, 6, 1))
        try profile.addIdea(title: "Climbing", minutes: 90, category: .movement, origin: .user, id: "idea-1")
        profile.markNotInterested("run")
        for _ in 0..<3 { profile.notePlanned("walk") }
        profile.notePlanned("gone")
        let record = builder.planningProfile(profile, updatedAt: date(2026, 6, 10))
        #expect(record.kind == .planningProfile && record.id == "current")
        #expect(record.payload["rules"]?.arrayValue?.first?["origin"] == "claude")
        #expect(record.payload["notInterested"] == [["id": "run", "title": "Go for a run"]])
        #expect(record.payload["oftenPlanned"] == [["id": "walk", "title": "Take a walk", "count": 3]])
        #expect(record.payload["customIdeas"]?.arrayValue?.first?["title"] == "Climbing")
        #expect(record.payload["options"]?["categories"]?.arrayValue?.count == TimeCategory.allCases.count)

        let days = (10...12).map { day in
            builder.dayContext(AvailabilityCalculator.day(date(2026, 6, day), events: [], rules: [], calendar: testCalendar), suggestions: nil,
                               includeTitles: true, activeHours: .standard, updatedAt: date(2026, 6, 10))
        }
        let reader = BridgeReader(calendar: testCalendar, now: date(2026, 6, 10, 12), records: days + [record])
        let today = try reader.run("get_day_context", arguments: [:])
        #expect(today["from"] == "2026-06-10" && today["to"] == "2026-06-10" && today["days"]?.arrayValue?.count == 1)
        #expect(today["days"]?.arrayValue?.first?["id"] == "2026-06-10" && today["note"] == nil)
        #expect(today["profile"] == record.payload)
        let more = try reader.run("get_day_context", arguments: ["date": "2026-06-11", "days": 5])
        #expect(more["days"]?.arrayValue?.compactMap { $0["date"]?.stringValue } == ["2026-06-11", "2026-06-12"])
        #expect(more["to"] == "2026-06-15" && more["note"] != nil)
        #expect(throws: BridgeReader.ReadError.self) { try reader.run("get_day_context", arguments: ["date": "June 11"]) }
        let empty = BridgeReader(calendar: testCalendar, now: date(2026, 6, 10, 12), records: [record])
        #expect(throws: BridgeReader.ReadError.self) { try empty.run("get_day_context", arguments: [:]) }
        #expect(BridgeReader.kinds(for: "get_day_context") == [.dayContext, .planningProfile])
    }
}

@Suite struct DayOutlookTests {
    let wednesday = date(2026, 6, 10)

    @Test func twoWeeksWithSuggestionsForTheFirstDays() {
        let input = DayOutlookInput(events: [timed("Arbeit", 10, 9, 17, recurring: true), timed("Arbeit", 11, 9, 17, recurring: true),
                                             allDay("Fronleichnam", 11, calendar: "Feiertage")])
        let now = date(2026, 6, 10, 18, 2)
        let days = DayOutlookBuilder.build(from: now, days: 14, input: input, suggestionDays: 2, now: now, calendar: testCalendar)
        #expect(days.count == 14)
        #expect(days.map { $0.suggestions != nil } == [true, true] + Array(repeating: false, count: 12))
        #expect(days[0].availability.kind == .workday)
        // Today's free time starts now, rounded up to five minutes.
        #expect(days[0].availability.free.first?.start == date(2026, 6, 10, 18, 5))
        #expect(days[1].availability.kind == .holiday)
        #expect(days[1].availability.freeMinutes == 15 * 60)
        #expect(days[2].availability.kind == .open)
        #expect(days[3].availability.kind == .weekend)
        #expect(DayMath.dayKey(days[13].availability.day, calendar: testCalendar) == "2026-06-23")
    }

    @Test func plannedThingsTakeTimeAndAreNotSuggestedAgain() throws {
        let task = TaskSnapshot(title: "Tax return", priority: .high, dueDate: date(2026, 6, 9))
        let habit = HabitSnapshot(name: "Water the garden", createdAt: date(2026, 1, 1))
        let now = date(2026, 6, 10, 6)
        let before = DayOutlookBuilder.build(from: wednesday, days: 1, input: DayOutlookInput(tasks: [task], habits: [habit]),
                                             suggestionDays: 1, now: now, calendar: testCalendar)[0]
        let suggestions = try #require(before.suggestions)
        let activity = try #require(suggestions.first { $0.kind == .activity })
        let chosen = suggestions.filter { $0.kind == .task || $0.kind == .habit || $0.id == activity.id }
        #expect(chosen.count == 3)
        let planned = chosen.map(DayOutlookBuilder.block(for:))
        #expect(planned.first { $0.taskID == task.id }?.kind == .task)

        let after = DayOutlookBuilder.build(from: wednesday, days: 1,
                                            input: DayOutlookInput(plannedBlocks: planned, tasks: [task], habits: [habit]),
                                            suggestionDays: 1, now: now, calendar: testCalendar)[0]
        let again = try #require(after.suggestions)
        #expect(!again.contains { $0.kind == .task || $0.kind == .habit || $0.id == activity.id })
        for block in planned {
            #expect(!after.availability.free.contains { $0.start < block.interval.end && block.interval.start < $0.end })
        }
        #expect(after.availability.freeMinutes < before.availability.freeMinutes)
    }

    @Test func suggestionsBecomeBlocksOfTheRightKind() {
        let id = UUID()
        let interval = DateInterval(start: date(2026, 6, 10, 18), duration: 30 * 60)
        let task = DaySuggestion(id: DaySuggestion.id(.task, id.uuidString), kind: .task, refID: id.uuidString, title: "Tax return",
                                 symbol: "checklist", interval: interval, reason: "Overdue")
        #expect(DayOutlookBuilder.block(for: task).taskID == id)
        #expect(DayOutlookBuilder.block(for: task).kind == .task)
        let goal = DaySuggestion(id: "goal:g", kind: .goal, refID: "g", title: "Work on “Thesis”", symbol: "target", interval: interval,
                                 reason: "Deadline in 10 days")
        #expect(DayOutlookBuilder.block(for: goal).kind == .focus)
        #expect(DayOutlookBuilder.block(for: goal).taskID == nil)
        let run = DaySuggestion(id: "activity:run", kind: .activity, refID: "run", title: "Go for a run", symbol: "figure.run",
                                interval: interval, reason: "Free until 22:00", category: .movement)
        #expect(DayOutlookBuilder.block(for: run).kind == .personal)
        #expect(DayOutlookBuilder.block(for: run).interval == interval)
        #expect(DayOutlookBuilder.block(for: run).title == "Go for a run")
    }
}

@Suite struct RefreshScheduleTests {
    func next(_ hour: Int, _ minute: Int = 0) -> Date {
        RefreshSchedule.nextRun(after: date(2026, 6, 10, hour, minute), calendar: testCalendar)
    }

    @Test func wakesBeforeTheMorningAndAtMostSixHoursApart() {
        #expect(next(14) == date(2026, 6, 10, 20))
        #expect(next(23) == date(2026, 6, 11, 4, 30))
        #expect(next(3) == date(2026, 6, 10, 4, 30))
        // Just before 04:30 the morning run is tomorrow's; six hours is sooner.
        #expect(next(4, 20) == date(2026, 6, 10, 10, 20))
    }
}
