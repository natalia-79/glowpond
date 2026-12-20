import XCTest
@testable import GlowPondCore

final class SanctuaryStoreTests: XCTestCase {

    func testLotusStageProgressionAcrossDailyProgress() {
        XCTAssertEqual(LotusStage.from(progress: 0.0), .restingBud)
        XCTAssertEqual(LotusStage.from(progress: 0.05), .awakening)
        XCTAssertEqual(LotusStage.from(progress: 0.30), .unfurling)
        XCTAssertEqual(LotusStage.from(progress: 0.55), .blooming)
        XCTAssertEqual(LotusStage.from(progress: 0.80), .fullBloom)
        XCTAssertEqual(LotusStage.from(progress: 1.00), .radiant)
    }

    func testMilestoneStageProgressionAcrossDaysVisited() {
        XCTAssertEqual(LotusStage.milestone(daysVisited: 0), .restingBud)
        XCTAssertEqual(LotusStage.milestone(daysVisited: 1), .awakening)
        XCTAssertEqual(LotusStage.milestone(daysVisited: 4), .unfurling)
        XCTAssertEqual(LotusStage.milestone(daysVisited: 10), .blooming)
        XCTAssertEqual(LotusStage.milestone(daysVisited: 20), .fullBloom)
        XCTAssertEqual(LotusStage.milestone(daysVisited: 35), .radiant)
    }

    func testTendMinuteAndMarkTodayComplete() {
        let store = SanctuaryStore(currentDay: "2026-12-20")
        XCTAssertEqual(store.lotus.target, 5)
        XCTAssertEqual(store.currentStage, .restingBud)

        store.tendMinute(on: "2026-12-20")
        XCTAssertEqual(store.lotus.todayMs, 60_000)
        XCTAssertEqual(store.lotus.daysVisited, 1)
        XCTAssertEqual(store.currentStage, .awakening)
        XCTAssertFalse(store.lotus.isCompletedToday)

        store.tendMinute(on: "2026-12-20")
        XCTAssertEqual(store.currentStage, .unfurling)

        store.markTodayComplete(on: "2026-12-20")
        XCTAssertEqual(store.lotus.todayMs, 300_000)
        XCTAssertEqual(store.currentStage, .radiant)
        XCTAssertTrue(store.lotus.isCompletedToday)
        XCTAssertEqual(store.lotus.completedDay, "2026-12-20")
    }

    func testDailyRolloverResetsTodayMsWithoutLosingDaysVisited() {
        let store = SanctuaryStore(currentDay: "2026-12-20")
        store.tendMinute(on: "2026-12-20")
        XCTAssertEqual(store.lotus.daysVisited, 1)
        XCTAssertEqual(store.lotus.todayMs, 60_000)

        // Visiting again after a multi-day break grows daysVisited and resets today's timer.
        store.recordVisit(on: "2026-12-25")
        XCTAssertEqual(store.lotus.daysVisited, 2)
        XCTAssertEqual(store.lotus.day, "2026-12-25")
        XCTAssertEqual(store.lotus.todayMs, 0)
        XCTAssertEqual(store.milestoneStage, .awakening)

        // Repeated visits on the same day do not double-count.
        store.recordVisit(on: "2026-12-25")
        XCTAssertEqual(store.lotus.daysVisited, 2)
    }

    func testReducedMotionDefaultsToStill() {
        let reduced = SanctuaryStore(reduceMotion: true, currentDay: "2026-12-20")
        XCTAssertEqual(reduced.comfort.motion, .still)

        let standard = SanctuaryStore(reduceMotion: false, currentDay: "2026-12-20")
        XCTAssertEqual(standard.comfort.motion, .gentle)
    }

    func testQuietAllSilencesAudioAndStartsOff() {
        let store = SanctuaryStore(currentDay: "2026-12-20")
        XCTAssertFalse(store.soundsEnabled)
        XCTAssertEqual(store.lotus.volumes, SoundMix(pad: 40, water: 30, chime: 20))

        store.setSoundsEnabled(true)
        XCTAssertTrue(store.soundsEnabled)

        store.quietAll()
        XCTAssertFalse(store.soundsEnabled)
        XCTAssertTrue(store.lotus.volumes.isQuiet)
        XCTAssertEqual(store.lotus.volumes, .silent)
    }

    func testTargetValidationAndIntentionLimit() {
        let store = SanctuaryStore(currentDay: "2026-12-20")
        XCTAssertTrue(store.setTargetMinutes(15))
        XCTAssertEqual(store.lotus.target, 15)

        XCTAssertFalse(store.setTargetMinutes(7))
        XCTAssertEqual(store.lotus.target, 15)

        let longText = "Take a very calm, unhurried evening tea beside the quiet pond"
        store.setIntention(longText)
        XCTAssertEqual(store.lotus.intention.count, LotusGoal.maxIntentionLength)
    }

    func testBreathingCycleStandardAndSlowerPace() {
        let standard = BreathingCycle(pace: .standard)
        XCTAssertEqual(standard.totalDuration, 12.0, accuracy: 0.001)

        let inhaleSample = standard.sample(atElapsedSeconds: 1.0)
        XCTAssertEqual(inhaleSample.phase, .inhale)
        XCTAssertEqual(inhaleSample.label, "Breathe in slowly")
        XCTAssertEqual(inhaleSample.remainingSeconds, 3)

        let holdSample = standard.sample(atElapsedSeconds: 4.5)
        XCTAssertEqual(holdSample.phase, .hold)
        XCTAssertEqual(holdSample.openness, 1.0, accuracy: 0.001)

        let slower = BreathingCycle(pace: .slower)
        XCTAssertEqual(slower.totalDuration, 18.0, accuracy: 0.001)
        let exhaleSample = slower.sample(atElapsedSeconds: 12.0)
        XCTAssertEqual(exhaleSample.phase, .exhale)
        XCTAssertEqual(exhaleSample.remainingSeconds, 6)
    }

    func testSnapshotJSONRoundTrip() throws {
        let store = SanctuaryStore(currentDay: "2026-12-20")
        store.setIntention("Evening tea")
        store.setTargetMinutes(10)
        store.tendMinute(on: "2026-12-20")
        store.setScene(.moonlit)
        store.updateComfort(motion: .still, theme: .paper, text: .spacious)

        let data = try store.exportSnapshotJSON()
        let restored = SanctuaryStore(currentDay: "2026-12-20")
        try restored.restore(fromSnapshotJSON: data)

        XCTAssertEqual(restored.lotus, store.lotus)
        XCTAssertEqual(restored.comfort, store.comfort)
        XCTAssertFalse(restored.soundsEnabled)
    }
}
