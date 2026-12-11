import Foundation
import HealthKit
import StandardCore

/// Apple Health through HealthKit — read only. STANDARD never writes to Health and keeps no
/// copy: values are read when a screen or widget snapshot needs them. Whether they may reach
/// Claude is decided by `ClaudePermissions.healthDataAuthorized`, not here.
@MainActor
public final class HealthKitProvider: HealthProviding {
    private let store = HKHealthStore()
    private let calendar: Calendar

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    public var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private var readTypes: Set<HKObjectType> {
        [HKCategoryType(.sleepAnalysis), HKQuantityType(.stepCount), HKQuantityType(.distanceWalkingRunning),
         HKQuantityType(.activeEnergyBurned), HKQuantityType(.restingHeartRate), HKQuantityType(.heartRate),
         HKQuantityType(.appleExerciseTime), HKObjectType.workoutType()]
    }

    public func requestAuthorization() async throws {
        guard isAvailable else { return }
        do {
            try await store.requestAuthorization(toShare: [], read: readTypes)
        } catch {
            throw HealthAccessError(error)
        }
    }

    public func sleepNights(days: Int) async -> [SleepNight]? {
        guard isAvailable else { return nil }
        let end = Date()
        // Start the evening before the first day so its night is complete.
        let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: end))!.addingTimeInterval(-6 * 3600)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: predicate)],
                                                 sortDescriptors: [SortDescriptor(\.startDate)])
        guard let samples = try? await descriptor.result(for: store) else { return nil }
        let mapped = samples.compactMap { sample -> SleepSample? in
            guard let stage = Self.stage(sample.value) else { return nil }
            return SleepSample(start: sample.startDate, end: sample.endDate, stage: stage)
        }
        return SleepAnalyzer.nights(from: mapped, calendar: calendar)
    }

    public func daySummaries(days: Int) async -> [HealthDaySummary] {
        guard isAvailable, days > 0 else { return [] }
        let today = calendar.startOfDay(for: Date())
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: today)!
        let end = calendar.date(byAdding: .day, value: 1, to: today)!
        let range = DateInterval(start: start, end: end)

        async let steps = statistics(.stepCount, unit: .count(), options: .cumulativeSum, range: range)
        async let distance = statistics(.distanceWalkingRunning, unit: .meter(), options: .cumulativeSum, range: range)
        async let energy = statistics(.activeEnergyBurned, unit: .kilocalorie(), options: .cumulativeSum, range: range)
        async let resting = statistics(.restingHeartRate, unit: Self.bpm, options: .discreteAverage, range: range)
        async let heart = statistics(.heartRate, unit: Self.bpm, options: .discreteAverage, range: range)
        async let exercise = statistics(.appleExerciseTime, unit: .minute(), options: .cumulativeSum, range: range)
        async let workouts = workouts(in: range)
        async let nights = sleepNights(days: days)

        let (s, d, e, r, h, x, w, n) = await (steps, distance, energy, resting, heart, exercise, workouts, nights)
        let sleepByDay = Dictionary((n ?? []).map { ($0.day, $0.asleep) }, uniquingKeysWith: { a, _ in a })
        return DayMath.days(in: range, calendar: calendar).map { day in
            HealthDaySummary(day: day, steps: s[day].map { Int($0.rounded()) }, distanceMeters: d[day], activeEnergyKilocalories: e[day],
                             restingHeartRate: r[day], averageHeartRate: h[day], exerciseMinutes: x[day].map { Int($0.rounded()) },
                             workouts: w.filter { calendar.isDate($0.start, inSameDayAs: day) },
                             sleepSeconds: sleepByDay[day].flatMap { $0 > 0 ? $0 : nil })
        }
    }

    // MARK: Private

    private static let bpm = HKUnit.count().unitDivided(by: .minute())

    private func statistics(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, options: HKStatisticsOptions,
                            range: DateInterval) async -> [Date: Double] {
        let type = HKQuantityType(identifier)
        let predicate = HKQuery.predicateForSamples(withStart: range.start, end: range.end)
        let descriptor = HKStatisticsCollectionQueryDescriptor(predicate: .quantitySample(type: type, predicate: predicate),
                                                               options: options, anchorDate: range.start,
                                                               intervalComponents: DateComponents(day: 1))
        guard let collection = try? await descriptor.result(for: store) else { return [:] }
        var values: [Date: Double] = [:]
        collection.enumerateStatistics(from: range.start, to: range.end) { statistics, _ in
            let quantity = options.contains(.cumulativeSum) ? statistics.sumQuantity() : statistics.averageQuantity()
            if let quantity { values[self.calendar.startOfDay(for: statistics.startDate)] = quantity.doubleValue(for: unit) }
        }
        return values
    }

    private func workouts(in range: DateInterval) async -> [WorkoutSummary] {
        let predicate = HKQuery.predicateForSamples(withStart: range.start, end: range.end)
        let descriptor = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [SortDescriptor(\.startDate)])
        guard let workouts = try? await descriptor.result(for: store) else { return [] }
        return workouts.map { workout in
            WorkoutSummary(activityName: Self.name(of: workout.workoutActivityType), start: workout.startDate, duration: workout.duration,
                           activeEnergyKilocalories: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?
                               .doubleValue(for: .kilocalorie()),
                           distanceMeters: workout.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?
                               .doubleValue(for: .meter()))
        }
    }

    private static func stage(_ value: Int) -> SleepSample.Stage? {
        switch HKCategoryValueSleepAnalysis(rawValue: value) {
        case .inBed: .inBed
        case .asleepUnspecified: .asleepUnspecified
        case .asleepCore: .core
        case .asleepDeep: .deep
        case .asleepREM: .rem
        case .awake: .awake
        default: nil
        }
    }

    private static func name(of type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: "Run"
        case .walking: "Walk"
        case .cycling: "Ride"
        case .swimming: "Swim"
        case .hiking: "Hike"
        case .yoga: "Yoga"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Strength"
        case .highIntensityIntervalTraining: "HIIT"
        case .rowing: "Rowing"
        case .elliptical: "Elliptical"
        case .pilates: "Pilates"
        case .dance, .socialDance, .cardioDance: "Dance"
        case .tennis: "Tennis"
        case .soccer: "Football"
        case .mindAndBody: "Mind & body"
        case .coreTraining: "Core"
        case .cooldown: "Cooldown"
        default: "Workout"
        }
    }
}

/// A failed request for Health access, explained. The common case on a sideloaded copy:
/// the tool that signed the app (for example Sideloadly with a free Apple ID) left out the
/// HealthKit entitlement, and HealthKit then refuses with "Missing com.apple.developer.healthkit
/// entitlement". Nothing in the app can add it back; the copy has to be signed with it.
public struct HealthAccessError: LocalizedError {
    public let underlying: String
    public let missingEntitlement: Bool

    public init(_ error: Error) {
        let ns = error as NSError
        underlying = "\(ns.localizedDescription) (\(ns.domain) \(ns.code))"
        missingEntitlement = ns.localizedDescription.localizedCaseInsensitiveContains("entitlement")
    }

    public var errorDescription: String? {
        guard missingEntitlement else { return "Apple Health could not be connected. \(underlying)" }
        return "This copy of STANDARD was signed without Apple Health access, so iOS refuses Health "
            + "before it can ask you. The signing tool (for example Sideloadly with a free Apple ID) "
            + "removed the permission. Everything else works. Health needs a copy signed with Health "
            + "access, for example with a paid Apple developer account or the TestFlight build. "
            + "Details: \(underlying)"
    }
}
