import XCTest
import Foundation
@testable import Wake

final class TimeOrderedIDTests: XCTestCase {

    func testBeginsWithTheTimeInMilliseconds() {
        // 0x018BCFE56800 milliseconds.
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let id = TimeOrderedID.make(now: now, random: (0, 0))
        XCTAssertEqual(id, "018BCFE5-6800-7000-8000-000000000000")
    }

    func testIsAVersion7UUIDWhateverTheRandomBits() throws {
        let id = TimeOrderedID.make(now: Date(timeIntervalSince1970: 1), random: (.max, .max))
        let uuid = try XCTUnwrap(UUID(uuidString: id), "parses as a UUID")
        XCTAssertEqual(uuid.uuid.6 >> 4, 7, "version 7")
        XCTAssertEqual(uuid.uuid.8 >> 6, 0b10, "the standard's variant")
        XCTAssertEqual(id, "00000000-03E8-7FFF-BFFF-FFFFFFFFFFFF")
    }

    func testLaterIDsSortAfterEarlierOnes() {
        let earlier = TimeOrderedID.make(now: Date(timeIntervalSince1970: 1_700_000_000), random: (.max, .max))
        let later = TimeOrderedID.make(now: Date(timeIntervalSince1970: 1_700_000_000.001), random: (0, 0))
        XCTAssertLessThan(earlier, later)
    }

    func testIDsMadeTogetherDiffer() {
        let now = Date()
        XCTAssertNotEqual(TimeOrderedID.make(now: now), TimeOrderedID.make(now: now))
    }
}
