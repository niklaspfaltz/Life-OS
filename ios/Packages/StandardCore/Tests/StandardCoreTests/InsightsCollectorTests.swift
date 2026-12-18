import Foundation
import Testing
@testable import StandardCore

@Suite struct InsightsTests {
    let now = date(2026, 6, 12, 18) // Friday

    func input(sleep: [SleepNight]?) -> InsightsInput {
        InsightsInput(
            tasks: [
                TaskSnapshot(title: "A", isCompleted: true, completedAt: date(2026, 6, 8, 10), createdAt: date(2026, 6, 8)),
                TaskSnapshot(title: "B", isCompleted: true, completedAt: date(2026, 6, 10, 10), createdAt: date(2026, 6, 1)),
                TaskSnapshot(title: "C", isCompleted: true, completedAt: date(2026, 6, 3, 10), createdAt: date(2026, 6, 1)),
                TaskSnapshot(title: "Late", dueDate: date(2026, 6, 9), createdAt: date(2026, 6, 8)),
            ],
            habits: [HabitSnapshot(name: "Read", createdAt: date(2026, 6, 1),
                                   completionDays: [date(2026, 6, 8), date(2026, 6, 9), date(2026, 6, 11)])],
            focusSessions: [
                FocusSessionSnapshot(startedAt: date(2026, 6, 9, 9), endedAt: date(2026, 6, 9, 10), focusedSeconds: 50 * 60, category: "Study"),
                FocusSessionSnapshot(startedAt: date(2026, 6, 11, 9), endedAt: date(2026, 6, 11, 10), focusedSeconds: 25 * 60, category: nil),
            ],
            sleepNights: sleep,
            goals: [GoalSnapshot(title: "Run", createdAt: date(2026, 1, 1), progressMode: .manual, manualProgress: 0.4)],
            journalDays: [date(2026, 6, 9), date(2026, 6, 1)]
        )
    }

    @Test func weeklySummaryUsesOnlyRecordedData() {
        let summary = InsightsCalculator.weekly(containing: now, input: input(sleep: nil), calendar: testCalendar, now: now)
        #expect(summary.period.start == date(2026, 6, 8))
        #expect(summary.tasksCompleted == 2)
        #expect(summary.tasksCreated == 2)
        #expect(summary.tasksOverdueAtEnd == 1)
        #expect(summary.focusMinutes == 75)
        #expect(summary.focusMinutesByCategory == ["Study": 50, "Uncategorised": 25])
        // Habit expected Mon–Fri (5 days up to now), done 3.
        #expect(summary.habitCompletionRate?.value == 0.6)
        #expect(summary.averageSleepHours == nil) // no data → omitted, not zero
        #expect(summary.journalEntries == 1)
        #expect(summary.averageGoalProgress?.value == 0.4)
        #expect(summary.days.count == 7)
        #expect(summary.tasksCompletedChange == 1) // previous week: 1 (task C)
    }

    @Test func sleepIncludedWhenAvailable() {
        let nights = [SleepNight(day: date(2026, 6, 9), asleep: 7 * 3600, inBed: 7 * 3600, stages: [:], bedtime: nil, wakeTime: nil),
                      SleepNight(day: date(2026, 6, 10), asleep: 8 * 3600, inBed: 8 * 3600, stages: [:], bedtime: nil, wakeTime: nil)]
        let summary = InsightsCalculator.weekly(containing: now, input: input(sleep: nights), calendar: testCalendar, now: now)
        #expect(summary.averageSleepHours == Metric(7.5))
    }

    @Test func monthlyComparesWithPreviousCalendarMonth() {
        let summary = InsightsCalculator.monthly(containing: now, input: input(sleep: nil), calendar: testCalendar, now: now)
        #expect(summary.period.start == date(2026, 6, 1))
        #expect(summary.days.count == 30)
        #expect(summary.tasksCompleted == 3)
        #expect(summary.tasksCompletedChange == 3)
    }

    @Test func goalProgressAndPace() {
        let goal = GoalSnapshot(title: "Book", deadline: date(2026, 12, 31), createdAt: date(2026, 1, 1),
                                progressMode: .milestones, milestonesTotal: 4, milestonesCompleted: 1)
        #expect(goal.progress == 0.25)
        #expect(goal.pace(now: date(2026, 7, 1)) == .behind)
        #expect(goal.pace(now: date(2026, 3, 1)) == .onTrack)
        #expect(goal.pace(now: date(2027, 1, 2)) == .pastDeadline)
        var done = goal
        done.completedAt = date(2026, 5, 1)
        #expect(done.progress == 1)
        #expect(GoalSnapshot(title: "x", createdAt: date(2026, 1, 1), progressMode: .tasks).progress == 0)
    }
}

@Suite struct CollectorTests {
    @Test func statisticsSumRecordedPricesPerCurrencyForOwnedItemsOnly() {
        let items = [
            CollectorItemSnapshot(name: "Speedmaster", brand: "Omega", categoryName: "Watches", purchasePrice: MoneyAmount(major: 6200, currencyCode: "EUR"), isFavorite: true),
            CollectorItemSnapshot(name: "Seiko 5", brand: "Seiko", categoryName: "Watches", purchasePrice: MoneyAmount(major: 249.99, currencyCode: "eur")),
            CollectorItemSnapshot(name: "Grand Seiko", brand: "Seiko", categoryName: "Watches", purchasePrice: MoneyAmount(major: 120000, currencyCode: "JPY")),
            CollectorItemSnapshot(name: "Aventus", brand: "Creed", categoryName: "Perfumes"),
            CollectorItemSnapshot(name: "Royal Oak", brand: "AP", categoryName: "Watches", purchasePrice: MoneyAmount(major: 40000, currencyCode: "EUR"), isWishlist: true),
        ]
        let stats = CollectorStatistics.compute(items)
        #expect(stats.ownedCount == 4)
        #expect(stats.wishlistCount == 1)
        #expect(stats.favoritesCount == 1)
        #expect(stats.countByCategory == ["Watches": 3, "Perfumes": 1])
        #expect(stats.recordedPurchaseTotals == [MoneyAmount(minorUnits: 644_999, currencyCode: "EUR"), MoneyAmount(minorUnits: 120_000, currencyCode: "JPY")])
        #expect(stats.itemsWithoutPrice == 1)
    }

    @Test func moneyUsesMinorUnits() {
        #expect(MoneyAmount(major: 19.995, currencyCode: "USD").minorUnits == 2000)
        #expect(MoneyAmount(major: 1500, currencyCode: "JPY").minorUnits == 1500)
        #expect(MoneyAmount(minorUnits: 1234, currencyCode: "KWD").majorValue == 1.234)
    }

    @Test func filterBySearchCategoryOwnershipAndSort() {
        let items = [
            CollectorItemSnapshot(name: "Submariner", brand: "Rolex", categoryName: "Watches", rating: 5),
            CollectorItemSnapshot(name: "Navitimer", brand: "Breitling", categoryName: "Watches", rating: 4, isWishlist: true),
            CollectorItemSnapshot(name: "Bleu", brand: "Chanel", categoryName: "Perfumes", rating: 3, isFavorite: true),
        ]
        #expect(CollectorFilter(searchText: "rolex").apply(items).map(\.name) == ["Submariner"])
        #expect(CollectorFilter(ownership: .wishlist).apply(items).map(\.name) == ["Navitimer"])
        #expect(CollectorFilter(category: "watches", ownership: .all, sort: .rating).apply(items).map(\.name) == ["Submariner", "Navitimer"])
        #expect(CollectorFilter(favoritesOnly: true).apply(items).map(\.name) == ["Bleu"])
    }
}
