import Foundation
import Testing
@testable import StandardCore

@Suite struct FreeTimeLogTests {
    @Test func recentActivitiesComeByDaysThenTime() {
        func entry(_ day: Int, _ activity: String, _ minutes: Int, hour: Int = 20) -> FreeTimeEntrySnapshot {
            FreeTimeEntrySnapshot(day: date(2026, 12, day), activity: activity, minutes: minutes, createdAt: date(2026, 12, day, hour))
        }
        let entries = [
            entry(1, "Gaming", 300), entry(2, "reading", 20), entry(3, "Reading ", 20),
            entry(4, "Walk", 30), entry(5, "Walk", 30, hour: 9), entry(6, "Cards", 30), entry(7, "Board games", 30),
        ]
        #expect(FreeTimeLog.recentActivities(entries) == ["Walk", "Reading", "Gaming", "Board games", "Cards"],
                "Two days before one; then more time; then by name; spelled as last written")
        #expect(FreeTimeLog.recentActivities(entries, limit: 2) == ["Walk", "Reading"])
        #expect(FreeTimeLog.recentActivities([]).isEmpty)
    }

    @Test func stepsGoInQuarterHoursAndFiveMinutesBelow() {
        #expect(FreeTimeLog.step(30, up: true) == 45)
        #expect(FreeTimeLog.step(40, up: true) == 45)
        #expect(FreeTimeLog.step(10, up: true) == 15)
        #expect(FreeTimeLog.step(1, up: true) == 5)
        #expect(FreeTimeLog.step(1435, up: true) == 1440)
        #expect(FreeTimeLog.step(1440, up: true) == 1440)
        #expect(FreeTimeLog.step(45, up: false) == 30)
        #expect(FreeTimeLog.step(40, up: false) == 30)
        #expect(FreeTimeLog.step(16, up: false) == 15)
        #expect(FreeTimeLog.step(15, up: false) == 10)
        #expect(FreeTimeLog.step(5, up: false) == 5)
        #expect(FreeTimeLog.step(3, up: false) == 3)
    }

    @Test func activitiesAreTidiedAndShareOneKey() throws {
        #expect(try FreeTimeLog.validatedActivity("  Video \n  games ") == "Video games")
        #expect(FreeTimeLog.key("Video games") == FreeTimeLog.key(" video   GAMES"))
        #expect(FreeTimeLog.key("Café") == FreeTimeLog.key("cafe"))
        #expect(FreeTimeLog.key("Fußball") == FreeTimeLog.key("Fussball"))
        #expect(throws: FreeTimeError.self) { try FreeTimeLog.validatedActivity("   ") }
        #expect(throws: FreeTimeError.self) { try FreeTimeLog.validatedActivity(String(repeating: "a", count: 61)) }
        #expect(try FreeTimeLog.validatedActivity(String(repeating: "a", count: 60)).count == 60)
    }

    @Test func timesStayWithinADay() throws {
        try FreeTimeLog.validate(minutes: 1)
        try FreeTimeLog.validate(minutes: 24 * 60)
        #expect(throws: FreeTimeError.self) { try FreeTimeLog.validate(minutes: 0) }
        #expect(throws: FreeTimeError.self) { try FreeTimeLog.validate(minutes: 24 * 60 + 1) }
        #expect(throws: FreeTimeError.self) { try FreeTimeLog.checkDay(totalMinutes: 24 * 60 + 5) }
        #expect(FreeTimeLog.duration(45) == "45 min")
        #expect(FreeTimeLog.duration(120) == "2 h")
        #expect(FreeTimeLog.duration(95) == "1 h 35 min")
    }

    @Test func addingTimeJoinsTheActivityOfThatDay() throws {
        let gaming = FreeTimeEntrySnapshot(day: date(2026, 12, 7), activity: "Gaming", minutes: 45, createdAt: date(2026, 12, 7, 20))
        let joined = try FreeTimeLog.add("gaming ", minutes: 30, to: [gaming])
        #expect(joined.inserts.isEmpty)
        #expect(joined.updates == [.init(id: gaming.id, activity: "Gaming", minutes: 75)])

        let new = try FreeTimeLog.add("Reading", minutes: 20, to: [gaming])
        #expect(new.inserts == [.init(activity: "Reading", minutes: 20)])
        #expect(new.updates.isEmpty && new.deletions.isEmpty)

        let long = FreeTimeEntrySnapshot(day: date(2026, 12, 7), activity: "Hike", minutes: 23 * 60, createdAt: date(2026, 12, 7, 8))
        #expect(throws: FreeTimeError.self) { try FreeTimeLog.add("Reading", minutes: 90, to: [long]) }
        #expect(throws: FreeTimeError.self) { try FreeTimeLog.add("", minutes: 10, to: []) }
    }

    @Test func renamingAnEntryToAnotherActivityOfTheDayJoinsThem() throws {
        let gaming = FreeTimeEntrySnapshot(day: date(2026, 12, 7), activity: "Gaming", minutes: 45, createdAt: date(2026, 12, 7, 20))
        let games = FreeTimeEntrySnapshot(day: date(2026, 12, 7), activity: "Games", minutes: 30, createdAt: date(2026, 12, 7, 21))
        let joined = try FreeTimeLog.edit(games.id, activity: "GAMING", minutes: 30, in: [gaming, games])
        #expect(joined.updates == [.init(id: gaming.id, activity: "Gaming", minutes: 75)])
        #expect(joined.deletions == [games.id])

        let changed = try FreeTimeLog.edit(gaming.id, activity: "Gaming with Tom", minutes: 60, in: [gaming, games])
        #expect(changed.updates == [.init(id: gaming.id, activity: "Gaming with Tom", minutes: 60)])
        #expect(changed.dayTotal(logged: [gaming, games]) == 90)
        #expect(throws: FreeTimeError.self) { try FreeTimeLog.edit(UUID(), activity: "Gaming", minutes: 10, in: [gaming]) }
    }
}

@Suite struct FreeTimeProfileTests {
    let now = date(2026, 12, 12, 21)

    @Test func claudeRatesAndTheUserHasTheLastWord() throws {
        var profile = FreeTimeProfile()
        try profile.rate("Gaming", as: .unproductive, reason: "  Fun, but nothing lasting. ", origin: .claude, now: now)
        #expect(profile.rating(for: "gaming")?.rating == .unproductive)
        #expect(profile.rating(for: "gaming")?.reason == "Fun, but nothing lasting.")

        try profile.rate("GAMING", as: .neutral, origin: .claude, now: now)
        #expect(profile.ratings.count == 1, "Claude can change its own rating")

        try profile.rate("gaming", as: .productive, origin: .user, now: now)
        #expect(profile.rating(for: "Gaming")?.origin == .user)
        do {
            try profile.rate("Gaming", as: .unproductive, origin: .claude, now: now)
            Issue.record("Claude must not overrule the user")
        } catch let error as FreeTimeError {
            #expect(error.message.contains("rated “gaming” as productive themselves"))
        }
        #expect(profile.rating(for: "Gaming")?.rating == .productive)

        profile.removeRating(for: "GAMING")
        try profile.rate("Gaming", as: .unproductive, origin: .claude, now: now)
        #expect(profile.rating(for: "Gaming")?.origin == .claude, "Once the user lets go, Claude may rate it again")
    }

    @Test func reasonsAndCountAreLimited() throws {
        var profile = FreeTimeProfile()
        #expect(throws: FreeTimeError.self) {
            try profile.rate("Gaming", as: .neutral, reason: String(repeating: "x", count: 201), origin: .claude, now: now)
        }
        for index in 0..<FreeTimeProfile.ratingLimit {
            try profile.rate("Activity \(index)", as: .neutral, origin: .claude, now: now)
        }
        #expect(throws: FreeTimeError.self) { try profile.rate("One more", as: .neutral, origin: .claude, now: now) }
        try profile.rate("Activity 7", as: .productive, origin: .claude, now: now)
        #expect(profile.rating(for: "activity 7")?.rating == .productive, "Changing one is still possible")
    }

    @Test func storedProfilesSurviveBrokenParts() throws {
        var profile = FreeTimeProfile()
        try profile.rate("Reading", as: .productive, reason: "Learns something", origin: .claude, now: now)
        try profile.rate("Scrolling", as: .unproductive, origin: .user, now: now)
        let data = try JSONEncoder().encode(profile)
        #expect(try JSONDecoder().decode(FreeTimeProfile.self, from: data) == profile)

        let broken = Data(#"{"ratings":[{"activity":"Reading","rating":"productive","reason":"","origin":"claude","updatedAt":0},{"activity":"X","rating":"great"}]}"#.utf8)
        let decoded = try JSONDecoder().decode(FreeTimeProfile.self, from: broken)
        #expect(decoded.ratings.map(\.activity) == ["Reading"])
        #expect(try JSONDecoder().decode(FreeTimeProfile.self, from: Data("{}".utf8)) == FreeTimeProfile())

        let twice = FreeTimeProfile(ratings: [
            FreeTimeActivityRating(activity: "Reading", rating: .productive, origin: .claude, updatedAt: now),
            FreeTimeActivityRating(activity: "reading", rating: .neutral, origin: .claude, updatedAt: now),
        ])
        #expect(twice.ratings.count == 1)
    }
}

@Suite struct FreeTimeWeekTests {
    let now = date(2026, 12, 12, 21)

    func entry(_ day: Int, _ activity: String, _ minutes: Int, month: Int = 12, hour: Int = 20) -> FreeTimeEntrySnapshot {
        FreeTimeEntrySnapshot(day: date(2026, month, day), activity: activity, minutes: minutes, createdAt: date(2026, month, day, hour))
    }

    @Test func weeksRunFromMondayToSunday() {
        // 2026-12-07 is a Monday.
        #expect(FreeTimeWeek.monday(of: date(2026, 12, 13, 23), calendar: testCalendar) == date(2026, 12, 7))
        #expect(FreeTimeWeek.monday(of: date(2026, 12, 7, 0, 30), calendar: testCalendar) == date(2026, 12, 7))
        var sundayFirst = testCalendar
        sundayFirst.firstWeekday = 1
        #expect(FreeTimeWeek.monday(of: date(2026, 12, 13, 12), calendar: sundayFirst) == date(2026, 12, 7),
                "Monday even where weeks start on Sunday")
        // The week of the change to summer time still has seven days.
        let dst = FreeTimeWeek.build(containing: date(2026, 3, 29, 12), entries: [], profile: FreeTimeProfile(), calendar: testCalendar)
        #expect(dst.days.count == 7)
        #expect(dst.start == date(2026, 3, 23))
        #expect(dst.end == date(2026, 3, 29))
    }

    @Test func theWeekAddsUpByRating() throws {
        var profile = FreeTimeProfile()
        try profile.rate("Gaming", as: .unproductive, reason: "Entertainment", origin: .claude, now: now)
        try profile.rate("Reading", as: .productive, origin: .user, now: now)
        let entries = [
            entry(7, "Gaming", 90), entry(8, "gaming", 60), entry(8, "Reading", 30, hour: 21),
            entry(10, "Walk", 45), entry(13, "Reading", 40),
            entry(6, "Gaming", 120), // Sunday before: last week
            entry(29, "Walk", 30, month: 11), // two weeks back: not counted
            entry(14, "Gaming", 300), // next Monday
        ]
        let week = FreeTimeWeek.build(containing: now, entries: entries, profile: profile, calendar: testCalendar)
        #expect(week.totals.unproductive == 150)
        #expect(week.totals.productive == 70)
        #expect(week.totals.unrated == 45)
        #expect(week.totals.neutral == 0)
        #expect(week.totals.total == 265)
        #expect(week.previous.unproductive == 120 && week.previous.total == 120)
        #expect(week.days.map(\.totals.total) == [90, 90, 0, 45, 0, 0, 40])
        #expect(week.activities.map(\.title) == ["gaming", "Reading", "Walk"], "Most time first, as written last")
        #expect(week.activities.map(\.days) == [2, 2, 1])
        #expect(week.activities.first?.rating?.reason == "Entertainment")
        #expect(week.unrated.map(\.title) == ["Walk"])
        #expect(abs(week.totals.share(.unproductive) - 150.0 / 265.0) < 0.0001)
        #expect(FreeTimeWeek.build(containing: date(2026, 11, 18), entries: entries, profile: profile, calendar: testCalendar).isEmpty)
        #expect(week.unproductiveComparison == "30 min more unproductive time than the week before.")
        let lastWeek = FreeTimeWeek.build(containing: date(2026, 12, 6), entries: entries, profile: profile, calendar: testCalendar)
        #expect(lastWeek.unproductiveComparison == "2 h more unproductive time than the week before.",
                "The week before that had 30 min, none of it unproductive")
        let nextWeek = FreeTimeWeek.build(containing: date(2026, 12, 14), entries: entries, profile: profile, calendar: testCalendar)
        #expect(nextWeek.unproductiveComparison == "2 h 30 min more unproductive time than the week before.")
        let quiet = FreeTimeWeek.build(containing: date(2026, 12, 21), entries: entries, profile: profile, calendar: testCalendar)
        #expect(quiet.unproductiveComparison == "5 h less unproductive time than the week before.")
        #expect(FreeTimeWeek.build(containing: date(2026, 11, 25), entries: entries, profile: profile, calendar: testCalendar)
            .unproductiveComparison == nil, "Nothing logged the week before")
    }

    @Test func barsStackProductiveFirstAndSkipEmptyParts() {
        var totals = FreeTimeTotals()
        totals.unproductive = 90
        totals.productive = 30
        totals.unrated = 15
        #expect(totals.segments == [
            FreeTimeTotals.Segment(rating: .productive, start: 0, end: 30),
            FreeTimeTotals.Segment(rating: .unproductive, start: 30, end: 120),
            FreeTimeTotals.Segment(rating: nil, start: 120, end: 135),
        ])
        #expect(FreeTimeTotals().segments.isEmpty)
    }

    @Test func equalTimesAreOrderedByName() {
        let week = FreeTimeWeek.build(containing: now, entries: [entry(8, "b", 30), entry(9, "A", 30)], profile: FreeTimeProfile(),
                                      calendar: testCalendar)
        #expect(week.activities.map(\.id) == ["a", "b"])
    }
}

@Suite struct EveningFreeTimeTests {
    func entry(_ activity: String, _ minutes: Int, hour: Int) -> FreeTimeEntrySnapshot {
        FreeTimeEntrySnapshot(day: date(2026, 12, 12), activity: activity, minutes: minutes, createdAt: date(2026, 12, 12, hour))
    }

    @Test func minutesFollowTheActivities() {
        var answers = EveningReviewAnswers()
        answers.addFreeTime("Gaming")
        #expect(answers.freeTimeMinutes(for: "gaming") == EveningReviewAnswers.defaultFreeTimeMinutes)
        answers.setFreeTimeMinutes(90, for: "GAMING")
        answers.setFreeTimeMinutes(5000, for: "Reading")
        #expect(answers.freeTimeItems.map(\.minutes) == [90], "Only chosen activities get a time")
        answers.setFreeTimeMinutes(5000, for: "Gaming")
        #expect(answers.freeTimeTotal == 24 * 60, "Clamped to a day")
        answers.removeFreeTime("gaming")
        #expect(answers.freeTimeMinutes.isEmpty)
        answers.addFreeTime(String(repeating: "x", count: 61))
        #expect(answers.freeTime.isEmpty, "Too long to log")
    }

    @Test func theReflectionStartsFromWhatWasLogged() {
        let gaming = entry("Gaming", 45, hour: 18)
        let again = entry("gaming", 30, hour: 19)
        let walk = entry("Walk", 20, hour: 12)
        var answers = EveningReviewAnswers()
        answers.prefillFreeTime([gaming, again, walk])
        answers.prefillFreeTime([gaming, again, walk])
        #expect(answers.freeTime == ["Walk", "Gaming"])
        #expect(answers.freeTimeItems.map(\.minutes) == [20, 75], "Added up once, however often it runs")
    }

    @Test func savingReplacesWhatChangedAndKeepsTheRest() {
        let gaming = entry("Gaming", 45, hour: 18)
        let again = entry("gaming", 30, hour: 19)
        let walk = entry("Walk", 20, hour: 12)
        let reading = entry("Reading", 15, hour: 22) // logged on another device after the sheet opened
        var answers = EveningReviewAnswers()
        answers.prefillFreeTime([gaming, again, walk])
        let prefilled = Set(answers.freeTime.map(FreeTimeLog.key))
        answers.removeFreeTime("walk")
        answers.addFreeTime("Board games", minutes: 60)

        let changes = EveningReviewComposer.freeTimeChanges(answers, logged: [gaming, again, walk, reading], prefilled: prefilled)
        #expect(changes.inserts == [.init(activity: "Board games", minutes: 60)])
        #expect(changes.updates == [.init(id: gaming.id, activity: "Gaming", minutes: 75)], "Two entries become one")
        #expect(Set(changes.deletions) == [again.id, walk.id])
        #expect(changes.dayTotal(logged: [gaming, again, walk, reading]) == 75 + 60 + 15)

        var unchanged = EveningReviewAnswers()
        unchanged.prefillFreeTime([walk])
        #expect(EveningReviewComposer.freeTimeChanges(unchanged, logged: [walk], prefilled: ["walk"]).isEmpty)
    }
}
