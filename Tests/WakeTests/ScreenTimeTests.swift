import XCTest
@testable import Wake

/// The foreground accumulator: what counts, what doesn't, what survives a relaunch or a
/// crash, and what erasure takes with it.
final class ScreenTimeTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1000)

    func testOnlyForegroundTimeCounts() {
        let screenTime = ScreenTime(store: InMemoryStore())

        screenTime.resumed(now: t0)
        screenTime.backgrounded(now: t0.addingTimeInterval(60))
        // An hour in the background contributes nothing.
        screenTime.resumed(now: t0.addingTimeInterval(3660))
        screenTime.backgrounded(now: t0.addingTimeInterval(3690))

        XCTAssertEqual(screenTime.total(now: t0.addingTimeInterval(3690)), 90)
    }

    func testTheSegmentInFlightCounts() {
        let screenTime = ScreenTime(store: InMemoryStore())

        screenTime.resumed(now: t0)

        XCTAssertEqual(screenTime.total(now: t0.addingTimeInterval(45)), 45)
    }

    func testReadingTwiceDoesntCountTwice() {
        let screenTime = ScreenTime(store: InMemoryStore())

        screenTime.resumed(now: t0)

        XCTAssertEqual(screenTime.total(now: t0.addingTimeInterval(45)), 45)
        XCTAssertEqual(screenTime.total(now: t0.addingTimeInterval(45)), 45)
        XCTAssertEqual(screenTime.total(now: t0.addingTimeInterval(50)), 50)
    }

    func testResumingTwiceKeepsTheSegmentInFlight() {
        let screenTime = ScreenTime(store: InMemoryStore())

        screenTime.resumed(now: t0)
        screenTime.resumed(now: t0.addingTimeInterval(30))

        XCTAssertEqual(screenTime.total(now: t0.addingTimeInterval(60)), 60, "the second resume is not a restart")
    }

    func testBackgroundingWithoutForegroundDoesNothing() {
        let screenTime = ScreenTime(store: InMemoryStore())

        screenTime.backgrounded(now: t0.addingTimeInterval(60))

        XCTAssertEqual(screenTime.total(now: t0.addingTimeInterval(60)), 0)
    }

    func testNothingCountsBeforeTheFirstResume() {
        let screenTime = ScreenTime(store: InMemoryStore())

        XCTAssertEqual(screenTime.total(now: t0.addingTimeInterval(500)), 0)
    }

    func testAClockMovingBackwardsCountsNothing() {
        let screenTime = ScreenTime(store: InMemoryStore())

        screenTime.resumed(now: t0)

        XCTAssertEqual(screenTime.total(now: t0.addingTimeInterval(-500)), 0)
    }

    func testTheTotalSurvivesARelaunch() {
        let store = InMemoryStore()
        let first = ScreenTime(store: store)
        first.resumed(now: t0)
        first.backgrounded(now: t0.addingTimeInterval(120))

        // A new process over the same store, which is what a relaunch is.
        let second = ScreenTime(store: store)

        XCTAssertEqual(second.total(now: t0.addingTimeInterval(500)), 120)
    }

    func testACrashLosesOnlyTheTimeSinceTheLastEvent() {
        let store = InMemoryStore()
        let first = ScreenTime(store: store)
        first.resumed(now: t0)
        XCTAssertEqual(first.total(now: t0.addingTimeInterval(100)), 100, "an event at 100s")
        // Crash at 150s, with no background transition.

        // Relaunched three days later.
        let relaunch = t0.addingTimeInterval(3 * 86_400)
        let second = ScreenTime(store: store)
        second.resumed(now: relaunch)

        XCTAssertEqual(second.total(now: relaunch), 100, "the downtime never counts")
        XCTAssertEqual(second.total(now: relaunch.addingTimeInterval(10)), 110)
    }

    func testResetErasesTheTotal() {
        let store = InMemoryStore()
        let screenTime = ScreenTime(store: store)
        screenTime.resumed(now: t0)
        screenTime.backgrounded(now: t0.addingTimeInterval(60))

        screenTime.reset()

        XCTAssertNil(store.string(forKey: Keys.screenTime))
        XCTAssertEqual(screenTime.total(now: t0.addingTimeInterval(60)), 0)
    }

    func testResetStopsCountingTheSegmentInFlight() {
        let store = InMemoryStore()
        let screenTime = ScreenTime(store: store)
        screenTime.resumed(now: t0)

        screenTime.reset()
        screenTime.backgrounded(now: t0.addingTimeInterval(60))

        XCTAssertNil(store.string(forKey: Keys.screenTime), "nothing is written after erasure")
    }
}
