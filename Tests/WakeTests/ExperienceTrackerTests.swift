import XCTest
@testable import Wake

final class ExperienceTrackerTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1000)
    private var tracker = ExperienceTracker()
    private var ids = CountingUUID()

    override func setUp() {
        tracker = ExperienceTracker()
        ids = CountingUUID()
    }

    private func stamp(
        _ intent: Wake.ExperienceIntent? = nil,
        at seconds: TimeInterval = 0,
        system: Bool = false
    ) -> Wake.ExperienceStamp {
        tracker.stamp(intent, now: t0.addingTimeInterval(seconds), countsAsActivity: !system, newID: ids.next)
    }

    func testAnEventOutsideAnyExperienceHasNoStamp() {
        XCTAssertEqual(stamp(), .none)
    }

    func testAStartOpensAndEventsInsideGetItsID() {
        XCTAssertEqual(stamp(.start("cooking")), .init(experience: "cooking", experienceID: "id-1", mark: .start))
        XCTAssertEqual(stamp(), .init(experience: "cooking", experienceID: "id-1"))
    }

    func testAnEndClosesIt() {
        _ = stamp(.start("cooking"))
        XCTAssertEqual(stamp(.end("cooking")), .init(experience: "cooking", experienceID: "id-1", mark: .end))
        XCTAssertEqual(stamp(), .none)
    }

    func testANestedStartRecordsItsParentAndOnlyThere() {
        _ = stamp(.start("cooking"))
        XCTAssertEqual(
            stamp(.start("tips")),
            .init(experience: "tips", experienceID: "id-2", parentID: "id-1", mark: .start)
        )
        XCTAssertEqual(stamp(), .init(experience: "tips", experienceID: "id-2"), "innermost ID, no parent")
    }

    func testEndingTheInnerReturnsToTheOuter() {
        _ = stamp(.start("cooking"))
        _ = stamp(.start("tips"))
        XCTAssertEqual(stamp(.end("tips")), .init(experience: "tips", experienceID: "id-2", mark: .end))
        XCTAssertEqual(stamp(), .init(experience: "cooking", experienceID: "id-1"))
    }

    func testEndingTheOuterClosesTheInner() {
        _ = stamp(.start("cooking"))
        _ = stamp(.start("tips"))
        XCTAssertEqual(stamp(.end("cooking")), .init(experience: "cooking", experienceID: "id-1", mark: .end))
        XCTAssertEqual(stamp(), .none, "Tips closed with it, unfinished")
    }

    func testARepeatStartIsAPlainEvent() {
        _ = stamp(.start("cooking"))
        XCTAssertEqual(stamp(.start("cooking")), .init(experience: "cooking", experienceID: "id-1"))
        XCTAssertEqual(stamp(.end("cooking")).experienceID, "id-1", "still the one attempt")
    }

    func testARepeatStartOfAnOuterExperienceKeepsTheInnermostID() {
        _ = stamp(.start("cooking"))
        _ = stamp(.start("tips"))
        XCTAssertEqual(stamp(.start("cooking")), .init(experience: "tips", experienceID: "id-2"))
    }

    func testAnEndWithNothingOpenIsAPlainEvent() {
        XCTAssertEqual(stamp(.end("cooking")), .none)
    }

    func testAnEndForAnotherExperienceKeepsTheOpenOne() {
        _ = stamp(.start("cooking"))
        XCTAssertEqual(stamp(.end("tips")), .init(experience: "cooking", experienceID: "id-1"))
    }

    func testThirtyMinutesWithNoEventsClosesEverything() {
        _ = stamp(.start("cooking"), at: 0)
        _ = stamp(.start("tips"), at: 10)
        XCTAssertEqual(stamp(at: 10 + ExperienceTracker.timeout + 1), .none)
    }

    func testEventsKeepAnExperienceOpenPastThirtyMinutes() {
        _ = stamp(.start("cooking"), at: 0)
        _ = stamp(at: ExperienceTracker.timeout - 1)
        XCTAssertEqual(stamp(at: ExperienceTracker.timeout * 2 - 2).experienceID, "id-1")
    }

    func testSystemEventsDontKeepAnExperienceOpen() {
        _ = stamp(.start("cooking"), at: 0)
        for minute in stride(from: 10.0, through: 50.0, by: 10.0) {
            _ = stamp(at: minute * 60, system: true)
        }
        XCTAssertEqual(stamp(at: 51 * 60), .none, "a sync failing every 10 minutes isn't someone cooking")
    }

    func testASystemEventInsideTheWindowStillGetsTheID() {
        _ = stamp(.start("cooking"), at: 0)
        XCTAssertEqual(stamp(at: 60, system: true).experienceID, "id-1")
    }

    func testASystemEventAfterTheTimeoutGetsNoID() {
        _ = stamp(.start("cooking"), at: 0)
        XCTAssertEqual(stamp(at: ExperienceTracker.timeout + 1, system: true), .none)
    }

    func testASystemEventThatStartsAnExperienceCounts() {
        _ = stamp(.start("paywall"), at: 0, system: true)
        XCTAssertEqual(stamp(at: ExperienceTracker.timeout - 1).experienceID, "id-1", "it started the clock")
    }

    func testASystemEventThatEndsAnExperienceStillEndsIt() {
        _ = stamp(.start("paywall"), at: 0)
        XCTAssertEqual(stamp(.end("paywall"), at: 60, system: true).mark, .end)
    }

    // MARK: A late end

    private var afterTimeout: TimeInterval { ExperienceTracker.timeout + 1 }

    func testALateEndStillEndsItsAttempt() {
        _ = stamp(.start("cooking"), at: 0)
        XCTAssertEqual(
            stamp(.end("cooking"), at: 70 * 60),
            .init(experience: "cooking", experienceID: "id-1", mark: .end),
            "they waited out a 70 minute timer, then tapped Finish"
        )
    }

    func testEventsAfterTheTimeoutStillDontJoinIt() {
        _ = stamp(.start("cooking"), at: 0)
        XCTAssertEqual(stamp(at: afterTimeout), .none)
        XCTAssertEqual(stamp(.end("cooking"), at: afterTimeout + 1).experienceID, "id-1")
    }

    func testALateEndOnlyCountsOnce() {
        _ = stamp(.start("cooking"), at: 0)
        _ = stamp(.end("cooking"), at: afterTimeout)
        XCTAssertEqual(stamp(.end("cooking"), at: afterTimeout + 1), .none)
    }

    func testANewAttemptMeansTheLapsedOneIsOver() {
        _ = stamp(.start("cooking"), at: 0)
        _ = stamp(.start("cooking"), at: afterTimeout)
        XCTAssertEqual(stamp(.end("cooking"), at: afterTimeout + 1).experienceID, "id-2", "it ends the new one")
        XCTAssertEqual(stamp(.end("cooking"), at: afterTimeout + 2), .none, "and the old one stays unfinished")
    }

    func testALateEndOfTheOuterClosesTheInner() {
        _ = stamp(.start("cooking"), at: 0)
        _ = stamp(.start("tips"), at: 1)
        XCTAssertEqual(stamp(.end("cooking"), at: 1 + afterTimeout).experienceID, "id-1")
        XCTAssertEqual(stamp(.end("tips"), at: 2 + afterTimeout), .none, "Tips ended with it, unfinished")
    }

    func testALateEndOfTheInnerLeavesTheOuterAbleToEnd() {
        _ = stamp(.start("cooking"), at: 0)
        _ = stamp(.start("tips"), at: 1)
        XCTAssertEqual(stamp(.end("tips"), at: 1 + afterTimeout).experienceID, "id-2")
        XCTAssertEqual(stamp(.end("cooking"), at: 2 + afterTimeout).experienceID, "id-1")
    }

    func testALateEndDoesntDisturbWhatsOpenNow() {
        _ = stamp(.start("cooking"), at: 0)
        _ = stamp(.start("paywall"), at: afterTimeout)
        XCTAssertEqual(stamp(.end("cooking"), at: afterTimeout + 1).experienceID, "id-1")
        XCTAssertEqual(stamp(at: afterTimeout + 2).experienceID, "id-2", "the paywall is still open")
    }

    func testAStartAfterTheTimeoutIsANewAttempt() {
        _ = stamp(.start("cooking"), at: 0)
        XCTAssertEqual(
            stamp(.start("cooking"), at: ExperienceTracker.timeout + 1),
            .init(experience: "cooking", experienceID: "id-2", mark: .start)
        )
    }
}
