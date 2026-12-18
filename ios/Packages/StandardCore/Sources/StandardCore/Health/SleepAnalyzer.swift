import Foundation

/// A sleep sample as reported by HealthKit (`HKCategoryValueSleepAnalysis`).
public struct SleepSample: Hashable, Sendable, Codable {
    public enum Stage: String, Codable, CaseIterable, Sendable {
        case inBed, asleepUnspecified, core, deep, rem, awake

        public var isAsleep: Bool {
            switch self {
            case .asleepUnspecified, .core, .deep, .rem: true
            case .inBed, .awake: false
            }
        }
    }

    public var start: Date
    public var end: Date
    public var stage: Stage

    public init(start: Date, end: Date, stage: Stage) {
        self.start = start
        self.end = max(start, end)
        self.stage = stage
    }

    var interval: DateInterval { DateInterval(start: start, end: end) }
}

/// One night of sleep, attributed to the day the user woke up.
public struct SleepNight: Hashable, Sendable, Codable {
    public var day: Date
    public var asleep: TimeInterval
    public var inBed: TimeInterval
    /// Duration per detailed stage. Empty when the source only reports "asleep".
    public var stages: [SleepSample.Stage: TimeInterval]
    public var bedtime: Date?
    public var wakeTime: Date?
    /// Merged sleep samples, excluding awake gaps. Older cached summaries have no intervals.
    public var asleepIntervals: [DateInterval]? = nil

    public var hasStageData: Bool {
        stages.keys.contains { $0 == .core || $0 == .deep || $0 == .rem }
    }
}

public struct SleepSummary: Hashable, Sendable, Codable {
    public var nights: [SleepNight]
    public var averageAsleep: TimeInterval?
    /// Standard deviation of bedtimes in minutes (lower = more consistent). Needs ≥ 2 nights.
    public var bedtimeVariabilityMinutes: Double?
    public var averageBedtimeMinutes: Int?
}

/// Turns raw sleep samples into nights. Overlapping samples from several sources
/// (iPhone + Apple Watch) are merged so time is never counted twice.
public enum SleepAnalyzer {
    /// Samples ending before this hour belong to that day's night; later ones to the next day.
    public static let dayBoundaryHour = 18

    public static func nights(from samples: [SleepSample], calendar: Calendar) -> [SleepNight] {
        let grouped = Dictionary(grouping: samples) { sleepDay(for: $0.end, calendar: calendar) }
        return grouped.map { day, daySamples in
            let asleepIntervals = daySamples.filter { $0.stage.isAsleep }.map(\.interval)
            let asleep = IntervalMath.totalDuration(asleepIntervals)
            let bedIntervals = daySamples.filter { $0.stage == .inBed }.map(\.interval) + asleepIntervals
            let inBed = IntervalMath.totalDuration(bedIntervals)
            var stages: [SleepSample.Stage: TimeInterval] = [:]
            for stage in SleepSample.Stage.allCases where stage != .inBed {
                let duration = IntervalMath.totalDuration(daySamples.filter { $0.stage == stage }.map(\.interval))
                if duration > 0 { stages[stage] = duration }
            }
            let merged = IntervalMath.merge(asleepIntervals)
            return SleepNight(day: day, asleep: asleep, inBed: inBed, stages: stages,
                              bedtime: merged.first?.start, wakeTime: merged.last?.end, asleepIntervals: merged)
        }
        .filter { $0.asleep > 0 || $0.inBed > 0 }
        .sorted { $0.day < $1.day }
    }

    public static func sleepDay(for end: Date, calendar: Calendar) -> Date {
        let hour = calendar.component(.hour, from: end)
        let day = calendar.startOfDay(for: end)
        return hour >= dayBoundaryHour ? DayMath.addDays(1, to: day, calendar: calendar) : day
    }

    public static func summary(of nights: [SleepNight], calendar: Calendar) -> SleepSummary {
        let withSleep = nights.filter { $0.asleep > 0 }
        let average = withSleep.isEmpty ? nil : withSleep.reduce(0) { $0 + $1.asleep } / Double(withSleep.count)

        // Express bedtimes as minutes relative to noon so 23:30 and 00:30 are 60 min apart.
        let bedtimes: [Double] = withSleep.compactMap { night in
            guard let bedtime = night.bedtime else { return nil }
            let minutes = DayMath.minutesSinceMidnight(bedtime, calendar: calendar)
            return Double((minutes - 12 * 60 + 24 * 60) % (24 * 60))
        }
        var variability: Double?
        var averageBedtime: Int?
        if !bedtimes.isEmpty {
            let mean = bedtimes.reduce(0, +) / Double(bedtimes.count)
            averageBedtime = (Int(mean.rounded()) + 12 * 60) % (24 * 60)
            if bedtimes.count >= 2 {
                let variance = bedtimes.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(bedtimes.count)
                variability = variance.squareRoot()
            }
        }
        return SleepSummary(nights: nights, averageAsleep: average, bedtimeVariabilityMinutes: variability,
                            averageBedtimeMinutes: averageBedtime)
    }
}

/// Aggregated health values for one day. Every field is optional: a value is present only
/// if the device actually recorded it and the user granted access.
public struct HealthDaySummary: Hashable, Sendable, Codable {
    public var day: Date
    public var steps: Int?
    public var distanceMeters: Double?
    public var activeEnergyKilocalories: Double?
    public var restingHeartRate: Double?
    public var averageHeartRate: Double?
    public var exerciseMinutes: Int?
    public var workouts: [WorkoutSummary]
    public var sleepSeconds: TimeInterval?

    public init(day: Date, steps: Int? = nil, distanceMeters: Double? = nil, activeEnergyKilocalories: Double? = nil,
                restingHeartRate: Double? = nil, averageHeartRate: Double? = nil, exerciseMinutes: Int? = nil,
                workouts: [WorkoutSummary] = [], sleepSeconds: TimeInterval? = nil) {
        self.day = day
        self.steps = steps
        self.distanceMeters = distanceMeters
        self.activeEnergyKilocalories = activeEnergyKilocalories
        self.restingHeartRate = restingHeartRate
        self.averageHeartRate = averageHeartRate
        self.exerciseMinutes = exerciseMinutes
        self.workouts = workouts
        self.sleepSeconds = sleepSeconds
    }

    public var hasAnyData: Bool {
        steps != nil || distanceMeters != nil || activeEnergyKilocalories != nil || restingHeartRate != nil
            || averageHeartRate != nil || exerciseMinutes != nil || !workouts.isEmpty || sleepSeconds != nil
    }
}

public struct WorkoutSummary: Hashable, Sendable, Codable {
    public var activityName: String
    public var start: Date
    public var duration: TimeInterval
    public var activeEnergyKilocalories: Double?
    public var distanceMeters: Double?

    public init(activityName: String, start: Date, duration: TimeInterval, activeEnergyKilocalories: Double? = nil, distanceMeters: Double? = nil) {
        self.activityName = activityName
        self.start = start
        self.duration = duration
        self.activeEnergyKilocalories = activeEnergyKilocalories
        self.distanceMeters = distanceMeters
    }
}
