import Foundation
import Testing
@testable import StandardCore

@Suite struct PhotoYearTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return c
    }()

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func photo(_ y: Int, _ m: Int, _ d: Int, addedHour: Int) -> DayPhotoRef {
        DayPhotoRef(id: UUID(), day: date(y, m, d), addedAt: date(y, m, d, addedHour))
    }

    @Test func firstPhotoOfEachDayWins() {
        let early = photo(2026, 3, 4, addedHour: 8)
        let late = photo(2026, 3, 4, addedHour: 20)
        let picked = PhotoOfTheDay.pick([late, early], calendar: calendar)
        #expect(picked.count == 1)
        #expect(picked["2026-03-04"]?.id == early.id)
    }

    @Test func reviewGroupsMonthsAndCountsStreaks() {
        let photos = [
            photo(2026, 1, 1, addedHour: 9), photo(2026, 1, 2, addedHour: 9), photo(2026, 1, 3, addedHour: 9),
            photo(2026, 1, 3, addedHour: 12),
            photo(2026, 5, 10, addedHour: 9),
            photo(2025, 12, 31, addedHour: 9),   // other year
        ]
        let review = PhotoYearReview.build(photos: photos, year: 2026, today: date(2026, 12, 11), calendar: calendar)
        #expect(review.daysWithPhoto == 4)
        #expect(review.months.map(\.month) == [1, 5])
        #expect(review.longestStreak == 3)
        #expect(review.busiestMonth == 1)
        #expect(review.daysSoFar == 345)
        #expect(review.photos.map(\.day) == review.photos.map(\.day).sorted())
    }

    @Test func pastYearCountsWholeYear() {
        let review = PhotoYearReview.build(photos: [], year: 2025, today: date(2026, 1, 5), calendar: calendar)
        #expect(review.daysSoFar == 365)
        #expect(review.isEmpty)
        #expect(review.coverage == 0)
    }

    @Test func reviewIsOfferedInDecemberAndJanuary() {
        #expect(PhotoOfTheDay.reviewYear(today: date(2026, 12, 11), calendar: calendar) == 2026)
        #expect(PhotoOfTheDay.reviewYear(today: date(2027, 1, 10), calendar: calendar) == 2026)
        #expect(PhotoOfTheDay.reviewYear(today: date(2026, 6, 1), calendar: calendar) == nil)
    }
}
