import XCTest
@testable import Wake

final class IdentityConsentTests: XCTestCase {

    private func makeCore(
        store: InMemoryStore,
        sink: CollectingSink = CollectingSink(),
        uuid: CountingUUID = CountingUUID()
    ) -> Wake.Core {
        Wake.Core(store: store, clock: ManualClock(date: Date(timeIntervalSince1970: 1_000)), sink: sink, uuid: uuid.next)
    }

    func testNothingWrittenAndNoEventsBeforeStart() {
        let store = InMemoryStore()
        let sink = CollectingSink()
        let core = makeCore(store: store, sink: sink)

        core.log(TestInteraction.unitsPicked(units: "metric"), type: .interaction, intent: .start("cooking"))

        XCTAssertTrue(store.isEmpty, "no disk writes before start")
        XCTAssertTrue(sink.received.isEmpty, "log no-ops before start")
    }

    func testStartCreatesInstallID() {
        let store = InMemoryStore()
        let core = makeCore(store: store)

        core.start(apiKey: "k")

        XCTAssertEqual(store.string(forKey: Keys.installID), "id-1")
    }

    func testInstallIDStableAcrossRestarts() {
        let store = InMemoryStore()
        let uuid = CountingUUID()
        let core = makeCore(store: store, uuid: uuid)

        core.start(apiKey: "k")
        core.start(apiKey: "k")

        XCTAssertEqual(store.string(forKey: Keys.installID), "id-1")
    }

    func testDeleteDataErasesIdentityAndDeactivates() {
        let store = InMemoryStore()
        let sink = CollectingSink()
        let core = makeCore(store: store, sink: sink)

        core.start(apiKey: "k")
        core.record(type: .system, name: "saveSucceeded")
        let before = sink.received.count

        core.deleteData()

        XCTAssertNil(store.string(forKey: Keys.installID))
        XCTAssertNil(store.integer(forKey: Keys.sequence))
        XCTAssertEqual(store.string(forKey: Keys.pendingErasureID), "id-1", "erasure queued for the beacon")

        core.record(type: .system, name: "saveSucceeded")
        XCTAssertEqual(sink.received.count, before, "log no-ops after deleteData")
    }

    func testDeleteDataClosesOpenExperiences() {
        let sink = CollectingSink()
        let core = makeCore(store: InMemoryStore(), sink: sink)
        core.start(apiKey: "k")
        core.log(TestInteraction.startTimerTapped, type: .interaction, intent: .start("cooking"))

        core.deleteData()
        core.start(apiKey: "k")
        core.record(type: .system, name: "saveSucceeded")

        XCTAssertNil(sink.received.last?.stamp.experienceID, "a fresh subject inherits nothing")
    }

    func testReStartAfterDeleteYieldsFreshID() {
        let store = InMemoryStore()
        let uuid = CountingUUID()
        let core = makeCore(store: store, uuid: uuid)

        core.start(apiKey: "k")
        let first = store.string(forKey: Keys.installID)
        core.deleteData()
        core.start(apiKey: "k")

        XCTAssertNotNil(store.string(forKey: Keys.installID))
        XCTAssertNotEqual(store.string(forKey: Keys.installID), first, "fresh id after re-consent")
    }
}
