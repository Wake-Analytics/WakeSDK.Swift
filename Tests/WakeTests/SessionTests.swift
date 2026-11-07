import XCTest
@testable import Wake

/// Unit tests for the session state machine. It takes explicit `now` values, so the
/// timeout logic is fully deterministic without real time.
final class SessionTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1000)

    private func makeManager(store: InMemoryStore = InMemoryStore(), timeout: TimeInterval = 1800) -> SessionManager {
        SessionManager(store: store, uuid: CountingUUID().next, timeout: timeout)
    }

    func testFreshActivationBeginsSession() {
        let sm = makeManager()
        XCTAssertNil(sm.currentSessionID)
        sm.activated(now: t0)
        XCTAssertNotNil(sm.currentSessionID)
    }

    func testResumeWithinTimeout() {
        let sm = makeManager()
        sm.activated(now: t0)
        let id = sm.currentSessionID
        sm.backgrounded(now: t0.addingTimeInterval(60))

        sm.activated(now: t0.addingTimeInterval(120))

        XCTAssertEqual(sm.currentSessionID, id, "same session")
    }

    func testNewSessionAfterTimeout() {
        let sm = makeManager()
        sm.activated(now: t0)
        let old = sm.currentSessionID
        sm.backgrounded(now: t0.addingTimeInterval(60))

        sm.activated(now: t0.addingTimeInterval(60 + 2000))

        XCTAssertNotEqual(sm.currentSessionID, old)
    }

    func testResetClearsSession() {
        let sm = makeManager()
        sm.activated(now: t0)
        sm.reset()
        XCTAssertNil(sm.currentSessionID)
    }
}
