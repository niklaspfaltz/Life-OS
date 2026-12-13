import Foundation
import Testing
@testable import StandardCore

private func event(_ title: String, _ start: Date, minutes: Int = 30, allDay: Bool = false) -> AgendaEvent {
    AgendaEvent(id: "\(title)-\(start.timeIntervalSince1970)", title: title, start: start,
                end: start.addingTimeInterval(allDay ? 86_400 : Double(minutes) * 60), isAllDay: allDay, source: .apple)
}

private func free(_ day: Date, events: [AgendaEvent] = []) -> DayAvailability {
    AvailabilityCalculator.day(day, events: events, rules: [], calendar: testCalendar)
}

@Suite struct CalendarCopyTests {
    @Test func theSameTitleAtAboutTheSameTimeIsAlreadyThere() {
        let walk = event("Take a walk", date(2026, 6, 10, 18))
        let events = [event("Arbeit", date(2026, 6, 10, 9), minutes: 480), walk]
        #expect(CalendarDuplicates.match(title: " take a WALK ", start: date(2026, 6, 10, 18, 10), in: events, calendar: testCalendar) == walk)
        #expect(CalendarDuplicates.match(title: "Take a walk", start: date(2026, 6, 10, 18, 20), in: events, calendar: testCalendar) == nil)
        #expect(CalendarDuplicates.match(title: "Go for a run", start: date(2026, 6, 10, 18), in: events, calendar: testCalendar) == nil)
        #expect(CalendarDuplicates.match(title: "  ", start: date(2026, 6, 10, 18), in: events, calendar: testCalendar) == nil)
        // All-day entries only match all-day entries of the same day.
        let trip = event("Day trip", date(2026, 6, 13), allDay: true)
        #expect(CalendarDuplicates.match(title: "Day trip", start: date(2026, 6, 13), isAllDay: true, in: [trip], calendar: testCalendar) == trip)
        #expect(CalendarDuplicates.match(title: "Day trip", start: date(2026, 6, 13, 0, 5), in: [trip], calendar: testCalendar) == nil)
        #expect(CalendarDuplicates.match(title: "Day trip", start: date(2026, 6, 14), isAllDay: true, in: [trip], calendar: testCalendar) == nil)
    }

    @Test func whatIsInTheCalendarIsNotSuggestedAgain() throws {
        let now = date(2026, 6, 10, 6)
        let day = date(2026, 6, 10)
        let before = try #require(DayOutlookBuilder.build(from: day, days: 1, input: DayOutlookInput(), suggestionDays: 1, now: now,
                                                         calendar: testCalendar).first?.suggestions)
        let idea = try #require(before.first { $0.kind == .activity })
        // "Add to calendar": the same title, now an entry of the day.
        let added = event(idea.title, idea.interval.start, minutes: idea.minutes)
        let after = try #require(DayOutlookBuilder.build(from: day, days: 1, input: DayOutlookInput(events: [added]), suggestionDays: 1,
                                                        now: now, calendar: testCalendar).first?.suggestions)
        #expect(!after.contains { $0.refID == idea.refID })
        // An entry of another day does not count.
        let tomorrow = event(idea.title, date(2026, 6, 11, 18), minutes: idea.minutes)
        let other = try #require(DayOutlookBuilder.build(from: day, days: 1, input: DayOutlookInput(events: [tomorrow]), suggestionDays: 1,
                                                        now: now, calendar: testCalendar).first?.suggestions)
        #expect(other.contains { $0.refID == idea.refID })
    }
}

@Suite struct LifeFocusTests {
    let workday = date(2026, 6, 10)

    @Test func ideasOfTheFocusComeFirst() {
        var sporty = PlanningProfile()
        sporty.toggleFocus(.fitness)
        // Across two weeks, a fitness focus brings movement into almost every day.
        var days = 0
        for day in 7...20 {
            let suggestions = DaySuggestionEngine.suggest(for: free(date(2026, 6, day)), profile: sporty, calendar: testCalendar)
            if suggestions.contains(where: { $0.category == .movement }) { days += 1 }
            for s in suggestions where s.category == .movement && (sporty.planned[s.refID] ?? 0) < 2 {
                #expect(s.reason == "Fits your focus: Fitness", "\(s.refID): \(s.reason)")
            }
        }
        #expect(days >= 12)
        #expect(sporty.focusCategories == [.movement])
        #expect(sporty.focus(for: ActivityIdea.builtIn.first { $0.id == "read" }!) == nil)
    }

    @Test func atMostThreeFocusesInTheOrderPicked() {
        var profile = PlanningProfile()
        for focus in [LifeFocus.calm, .learning, .people, .fitness] { profile.toggleFocus(focus) }
        #expect(profile.focuses == [.calm, .learning, .people])
        profile.toggleFocus(.learning)
        #expect(profile.focuses == [.calm, .people])
        #expect(PlanningProfile(focuses: [.home, .home, .calm, .fitness, .people]).focuses == [.home, .calm, .fitness])
    }

    @Test func focusesSurviveStorageAndUnknownOnesAreDropped() throws {
        let profile = PlanningProfile(focuses: [.outdoors, .creativity])
        let data = try JSONEncoder().encode(profile)
        #expect(try JSONDecoder().decode(PlanningProfile.self, from: data) == profile)
        let future = Data(#"{"focuses":["outdoors","astronomy","calm"],"morningPlanner":false}"#.utf8)
        let decoded = try JSONDecoder().decode(PlanningProfile.self, from: future)
        #expect(decoded.focuses == [.outdoors, .calm] && !decoded.morningPlanner)
        // Profiles stored before focuses existed.
        #expect(try JSONDecoder().decode(PlanningProfile.self, from: Data(#"{"suggestTasks":false}"#.utf8)).focuses.isEmpty)
    }

    @Test func homeStartsWithTheCardsThatMatter() {
        #expect(DashboardLayout.starting(with: []) == .default)
        let layout = DashboardLayout.starting(with: [.productivity, .calm])
        #expect(Array(layout.visibleSections.prefix(8)) == [.todayOverview, .weather, .tasks, .focus, .agenda, .replies, .journalPrompt, .sleep])
        // Screen time is off by default, but part of a calm focus.
        #expect(layout.isVisible(.screenTime))
        #expect(!layout.isVisible(.flipClock))
        #expect(Set(layout.order) == Set(DashboardSection.allCases) && layout.order.count == DashboardSection.allCases.count)
        // Weather stays near the top when a focus lists it.
        #expect(Array(DashboardLayout.starting(with: [.outdoors]).visibleSections.prefix(4)) == [.todayOverview, .weather, .dayIdeas, .habits])
    }

    @Test func everyFocusIsComplete() {
        for focus in LifeFocus.allCases {
            #expect(!focus.title.isEmpty && !focus.summary.isEmpty && !focus.symbol.isEmpty)
            #expect(!focus.categories.isEmpty && !focus.homeSections.isEmpty)
        }
        // Between them, the focuses cover every kind of idea.
        #expect(LifeFocus.allCases.reduce(into: Set<ActivityIdea.Category>()) { $0.formUnion($1.categories) }
            == Set(ActivityIdea.Category.allCases))
    }

    @Test func claudeSeesTheFocuses() {
        let record = BridgePayloadBuilder(calendar: testCalendar).planningProfile(PlanningProfile(focuses: [.learning]), updatedAt: date(2026, 6, 10))
        #expect(record.payload["focuses"] == ["learning"])
        #expect(record.payload["options"]?["focuses"]?.arrayValue?.count == LifeFocus.allCases.count)
    }
}

@Suite struct IdeaWeatherTests {
    /// A forecast for Wednesday 10 June 2026: rain 14:00–18:00, 21 °C.
    func rainyAfternoon(unit: TemperatureUnit = .celsius, high: Double = 21) -> WeatherReport {
        let hours = (0..<24).map { hour in
            WeatherReport.Hour(time: date(2026, 6, 10, hour), temperature: 18, code: (14..<18).contains(hour) ? 63 : 1,
                               precipitationChance: (14..<18).contains(hour) ? 80 : 5)
        }
        return WeatherReport(fetchedAt: date(2026, 6, 10, 6), unit: unit, temperature: 18, code: 1, isDay: true, hours: hours,
                             days: [.init(date: date(2026, 6, 10), code: 63, high: high, low: 12)])
    }

    @Test func theForecastSaysWhenItIsWetAndWhetherItIsMild() {
        let weather = IdeaWeather(report: rainyAfternoon(), calendar: testCalendar)
        #expect(weather.isWet(DateInterval(start: date(2026, 6, 10, 15), duration: 1800)))
        #expect(weather.isWet(DateInterval(start: date(2026, 6, 10, 13, 45), duration: 1800)))
        #expect(!weather.isWet(DateInterval(start: date(2026, 6, 10, 18), duration: 3600)))
        // Unknown hours count as dry.
        #expect(!weather.isWet(DateInterval(start: date(2026, 6, 12, 15), duration: 3600)))
        #expect(weather.isMild(dayKey: "2026-06-10") && !weather.isMild(dayKey: "2026-06-11"))
        // °F is turned into °C first: 95 °F is too hot.
        #expect(!IdeaWeather(report: rainyAfternoon(unit: .fahrenheit, high: 95), calendar: testCalendar).isMild(dayKey: "2026-06-10"))
        #expect(IdeaWeather(report: rainyAfternoon(unit: .fahrenheit, high: 70), calendar: testCalendar).isMild(dayKey: "2026-06-10"))
    }

    @Test func outdoorIdeasStayOutOfTheRain() {
        // The whole day is free; rain in the afternoon.
        let weather = IdeaWeather(report: rainyAfternoon(), calendar: testCalendar)
        var outdoorDays = 0
        for day in 7...20 {
            let date = date(2026, 6, day)
            let shifted = IdeaWeather(wetHours: weather.wetHours.map { DateInterval(start: $0.start.addingTimeInterval(Double(day - 10) * 86_400), duration: 3600) },
                                      highs: [DayMath.dayKey(date, calendar: testCalendar): 21])
            let suggestions = DaySuggestionEngine.suggest(for: free(date), profile: PlanningProfile(), weather: shifted, calendar: testCalendar)
            for s in suggestions where s.kind == .activity {
                let idea = ActivityIdea.builtIn.first { $0.id == s.refID }!
                if idea.isOutdoor {
                    outdoorDays += 1
                    #expect(!shifted.isWet(s.interval), "\(idea.id) in the rain")
                    #expect(s.reason == "Dry and mild outside", "\(idea.id): \(s.reason)")
                } else if shifted.isWet(s.interval) {
                    #expect(s.reason == "Rain outside: good time for this", "\(idea.id): \(s.reason)")
                }
            }
        }
        #expect(outdoorDays > 0)
        // Without a forecast nothing changes.
        let plain = DaySuggestionEngine.suggest(for: free(workday), profile: PlanningProfile(), calendar: testCalendar)
        #expect(plain == DaySuggestionEngine.suggest(for: free(workday), profile: PlanningProfile(), weather: nil, calendar: testCalendar))
    }

    let workday = date(2026, 6, 10)

    @Test func outdoorIdeasAreTheOnesOutside() {
        let outdoor = Set(ActivityIdea.builtIn.filter(\.isOutdoor).map(\.id))
        #expect(outdoor.isSuperset(of: ["run", "walk", "bike", "hike", "picnic", "sunset"]))
        #expect(outdoor.isDisjoint(with: ["read", "yoga", "cook", "museum", "swim"]))
    }
}

@Suite struct JournalVarietyTests {
    @Test func anotherQuestionReachesEveryPromptWithoutRepeating() {
        for moment in JournalMoment.allCases {
            let list = moment == .morning ? JournalPrompts.morning : JournalPrompts.evening
            let day = date(2026, 6, 10, 20)
            let asked = (0..<list.count).map { JournalPrompts.prompt(for: day, moment: moment, offset: $0, calendar: testCalendar) }
            #expect(Set(asked).count == list.count, "\(moment)")
            #expect(asked[0] == JournalPrompts.prompt(for: day, moment: moment, calendar: testCalendar))
            // "Another question" is not simply tomorrow's.
            let tomorrow = JournalPrompts.prompt(for: date(2026, 6, 11, 20), moment: moment, calendar: testCalendar)
            #expect(asked[1] != tomorrow)
            // Days before the reference date work too.
            #expect(list.contains(JournalPrompts.prompt(for: date(2019, 3, 1), moment: moment, offset: 5, calendar: testCalendar)))
        }
        #expect(JournalPrompts.evening.count >= 40 && JournalPrompts.morning.count >= 24)
        #expect(Set(JournalPrompts.evening).count == JournalPrompts.evening.count)
        #expect(Set(JournalPrompts.morning).count == JournalPrompts.morning.count)
    }

    @Test func templatesFitTheMomentAndAddToWhatIsWritten() throws {
        let ids = JournalTemplate.all.map(\.id)
        #expect(Set(ids).count == ids.count && ids.count >= 10)
        let morning = JournalTemplate.templates(for: .morning).map(\.id)
        let evening = JournalTemplate.templates(for: .evening).map(\.id)
        #expect(morning.first == "intentions" && morning.contains("brain-dump") && !morning.contains("three-good-things"))
        #expect(evening.first == "three-good-things" && evening.contains("letter") && !evening.contains("intentions"))
        let dump = try #require(JournalTemplate.all.first { $0.id == "brain-dump" })
        #expect(JournalTemplate.insert(dump, into: "  \n") == dump.text)
        #expect(JournalTemplate.insert(dump, into: "Long day.\n") == "Long day.\n\n" + dump.text)
    }
}
