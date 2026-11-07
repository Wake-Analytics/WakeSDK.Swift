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

    private func stamp(_ intent: Wake.ExperienceIntent? = nil, at seconds: TimeInterval = 0) -> Wake.ExperienceStamp {
        tracker.stamp(intent, now: t0.addingTimeInterval(seconds), newID: ids.next)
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

    func testAStartAfterTheTimeoutIsANewAttempt() {
        _ = stamp(.start("cooking"), at: 0)
        XCTAssertEqual(
            stamp(.start("cooking"), at: ExperienceTracker.timeout + 1),
            .init(experience: "cooking", experienceID: "id-2", mark: .start)
        )
    }
}
