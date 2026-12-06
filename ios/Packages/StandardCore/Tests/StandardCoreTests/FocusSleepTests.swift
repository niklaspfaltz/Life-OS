import Foundation
import Testing
@testable import StandardCore

@Suite struct FocusTimerTests {
    let t0 = date(2026, 6, 10, 9)

    @Test func singleTimerFinishesAndCountsFocus() {
        var state = FocusTimerState(configuration: FocusConfiguration(mode: .timer, focusMinutes: 25))
        state.start(now: t0, label: "Essay")
        #expect(state.status == .running)
        #expect(state.remaining(now: t0.addingTimeInterval(60)) == 24 * 60)
        let events = state.tick(now: t0.addingTimeInterval(26 * 60))
        #expect(events == [.phaseCompleted(.focus), .sessionFinished])
        #expect(state.status == .finished)
        #expect(state.focusedSeconds(now: t0.addingTimeInterval(30 * 60)) == 25 * 60)
        #expect(state.label == "Essay")
    }

    @Test func pauseAndResumeExcludePausedTime() {
        var state = FocusTimerState(configuration: FocusConfiguration(mode: .timer, focusMinutes: 25))
        state.start(now: t0)
        state.pause(now: t0.addingTimeInterval(10 * 60))
        #expect(state.status == .paused)
        #expect(state.remaining(now: t0.addingTimeInterval(20 * 60)) == 15 * 60)
        state.resume(now: t0.addingTimeInterval(30 * 60))
        #expect(state.phaseEndsAt == t0.addingTimeInterval(45 * 60))
        state.tick(now: t0.addingTimeInterval(50 * 60))
        #expect(state.status == .finished)
        #expect(state.accumulatedFocusSeconds == 25 * 60)
    }

    @Test func pomodoroCyclesWithLongBreak() {
        let config = FocusConfiguration(mode: .pomodoro, focusMinutes: 25, shortBreakMinutes: 5, longBreakMinutes: 15,
                                        cyclesBeforeLongBreak: 2, totalCycles: 3)
        var state = FocusTimerState(configuration: config)
        state.start(now: t0)
        state.tick(now: t0.addingTimeInterval(25 * 60))
        #expect(state.phase == .shortBreak)
        state.tick(now: t0.addingTimeInterval(30 * 60))
        #expect(state.phase == .focus)
        #expect(state.cycle == 2)
        state.tick(now: t0.addingTimeInterval(55 * 60))
        #expect(state.phase == .longBreak)
        // Jump far ahead: long break ends, cycle 3 runs and the session finishes.
        let events = state.tick(now: t0.addingTimeInterval(200 * 60))
        #expect(events.last == .sessionFinished)
        #expect(state.status == .finished)
        #expect(state.accumulatedFocusSeconds == 75 * 60)
    }

    @Test func stoppingEarlyKeepsFocusedTime() {
        var state = FocusTimerState(configuration: FocusConfiguration(mode: .timer, focusMinutes: 50))
        state.start(now: t0)
        state.stop(now: t0.addingTimeInterval(12 * 60))
        #expect(state.status == .finished)
        #expect(state.accumulatedFocusSeconds == 12 * 60)
    }

    @Test func skipBreakStartsNextFocus() {
        var state = FocusTimerState(configuration: .pomodoro)
        state.start(now: t0)
        state.tick(now: t0.addingTimeInterval(25 * 60))
        #expect(state.phase == .shortBreak)
        state.skipPhase(now: t0.addingTimeInterval(26 * 60))
        #expect(state.phase == .focus)
        #expect(state.phaseEndsAt == t0.addingTimeInterval(51 * 60))
    }
}

@Suite struct SleepTests {
    @Test func overlappingSourcesAreNotDoubleCounted() {
        let samples = [
            // iPhone: asleep 23:00–07:00
            SleepSample(start: date(2026, 6, 9, 23), end: date(2026, 6, 10, 7), stage: .asleepUnspecified),
            // Watch: detailed stages overlapping the same night
            SleepSample(start: date(2026, 6, 9, 23, 15), end: date(2026, 6, 10, 2), stage: .core),
            SleepSample(start: date(2026, 6, 10, 2), end: date(2026, 6, 10, 3), stage: .deep),
            SleepSample(start: date(2026, 6, 10, 3), end: date(2026, 6, 10, 3, 20), stage: .awake),
            SleepSample(start: date(2026, 6, 10, 3, 20), end: date(2026, 6, 10, 6, 50), stage: .rem),
            SleepSample(start: date(2026, 6, 9, 22, 45), end: date(2026, 6, 10, 7, 5), stage: .inBed),
        ]
        let nights = SleepAnalyzer.nights(from: samples, calendar: testCalendar)
        #expect(nights.count == 1)
        let night = nights[0]
        #expect(night.day == date(2026, 6, 10))
        #expect(night.asleep == 8 * 3600)
        #expect(night.inBed == 8 * 3600 + 20 * 60)
        #expect(night.stages[.deep] == 3600)
        #expect(night.hasStageData)
        #expect(night.bedtime == date(2026, 6, 9, 23))
        #expect(night.wakeTime == date(2026, 6, 10, 7))
    }

    @Test func napsAfterBoundaryBelongToNextDay() {
        #expect(SleepAnalyzer.sleepDay(for: date(2026, 6, 10, 19), calendar: testCalendar) == date(2026, 6, 11))
        #expect(SleepAnalyzer.sleepDay(for: date(2026, 6, 10, 14), calendar: testCalendar) == date(2026, 6, 10))
    }

    @Test func bedtimeConsistencyHandlesMidnight() {
        let nights = [
            SleepNight(day: date(2026, 6, 10), asleep: 7 * 3600, inBed: 7 * 3600, stages: [:], bedtime: date(2026, 6, 9, 23, 30), wakeTime: nil),
            SleepNight(day: date(2026, 6, 11), asleep: 8 * 3600, inBed: 8 * 3600, stages: [:], bedtime: date(2026, 6, 11, 0, 30), wakeTime: nil),
        ]
        let summary = SleepAnalyzer.summary(of: nights, calendar: testCalendar)
        #expect(summary.averageAsleep == 7.5 * 3600)
        #expect(summary.bedtimeVariabilityMinutes == 30)
        #expect(summary.averageBedtimeMinutes == 0) // midnight
    }

    @Test func emptyDataYieldsNoAverages() {
        let summary = SleepAnalyzer.summary(of: [], calendar: testCalendar)
        #expect(summary.averageAsleep == nil)
        #expect(summary.bedtimeVariabilityMinutes == nil)
        #expect(!HealthDaySummary(day: date(2026, 6, 10)).hasAnyData)
    }
}
