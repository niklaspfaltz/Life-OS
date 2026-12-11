import Foundation

/// A journal photo reduced to what the album needs: which day it belongs to and when it was added.
public struct DayPhotoRef: Hashable, Sendable, Identifiable {
    public let id: UUID
    public let day: Date
    public let addedAt: Date

    public init(id: UUID, day: Date, addedAt: Date) {
        self.id = id
        self.day = day
        self.addedAt = addedAt
    }
}

/// One photo per day for the journal's photo album.
public enum PhotoOfTheDay {
    /// The photo of each day: the first one added that day. Keyed by day key (yyyy-MM-dd).
    public static func pick(_ photos: [DayPhotoRef], calendar: Calendar) -> [String: DayPhotoRef] {
        var result: [String: DayPhotoRef] = [:]
        for photo in photos {
            let key = DayMath.dayKey(photo.day, calendar: calendar)
            if let existing = result[key], existing.addedAt <= photo.addedAt { continue }
            result[key] = photo
        }
        return result
    }

    /// The year a review is offered for: in December the current year, in January the one before.
    public static func reviewYear(today: Date, calendar: Calendar) -> Int? {
        let parts = calendar.dateComponents([.year, .month], from: today)
        guard let year = parts.year, let month = parts.month else { return nil }
        switch month {
        case 12: return year
        case 1: return year - 1
        default: return nil
        }
    }
}

/// A year in photos: one photo per day, grouped by month, with a few numbers.
public struct PhotoYearReview: Hashable, Sendable, Identifiable {
    public struct Month: Hashable, Sendable, Identifiable {
        public let month: Int
        public let start: Date
        public let photos: [DayPhotoRef]
        public var id: Int { month }
    }

    public let year: Int
    /// Photos of the day in order.
    public let photos: [DayPhotoRef]
    /// Only months with at least one photo.
    public let months: [Month]
    public let daysWithPhoto: Int
    /// Days of the year so far (the whole year once it is over).
    public let daysSoFar: Int
    public let longestStreak: Int
    public let busiestMonth: Int?

    public var id: Int { year }
    public var coverage: Double { daysSoFar == 0 ? 0 : Double(daysWithPhoto) / Double(daysSoFar) }
    public var isEmpty: Bool { photos.isEmpty }

    public static func build(photos: [DayPhotoRef], year: Int, today: Date, calendar: Calendar) -> PhotoYearReview {
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) else {
            return PhotoYearReview(year: year, photos: [], months: [], daysWithPhoto: 0, daysSoFar: 0, longestStreak: 0, busiestMonth: nil)
        }
        let inYear = photos.filter { $0.day >= start && $0.day < end }
        let picked = PhotoOfTheDay.pick(inYear, calendar: calendar).values.sorted { $0.day < $1.day }

        var months: [Month] = []
        for month in 1...12 {
            let items = picked.filter { calendar.component(.month, from: $0.day) == month }
            guard !items.isEmpty, let monthStart = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { continue }
            months.append(Month(month: month, start: monthStart, photos: items))
        }

        let lastDay = min(calendar.startOfDay(for: today), calendar.date(byAdding: .day, value: -1, to: end)!)
        let daysSoFar = lastDay < start ? 0 : (calendar.dateComponents([.day], from: start, to: lastDay).day ?? 0) + 1

        var longest = 0
        var run = 0
        var previous: Date?
        for photo in picked {
            let day = calendar.startOfDay(for: photo.day)
            if let previous, calendar.date(byAdding: .day, value: 1, to: previous) == day { run += 1 } else { run = 1 }
            longest = max(longest, run)
            previous = day
        }

        let busiest = months.max { a, b in a.photos.count < b.photos.count || (a.photos.count == b.photos.count && a.month > b.month) }
        return PhotoYearReview(year: year, photos: picked, months: months, daysWithPhoto: picked.count, daysSoFar: daysSoFar,
                               longestStreak: longest, busiestMonth: busiest?.month)
    }
}
