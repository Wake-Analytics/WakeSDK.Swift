import XCTest
@testable import Wake

final class SequenceTests: XCTestCase {

    private func makeCore(store: InMemoryStore, sink: CollectingSink) -> Wake.Core {
        Wake.Core(store: store, clock: ManualClock(date: Date(timeIntervalSince1970: 0)), sink: sink, uuid: CountingUUID().next)
    }

    /// The sequence numbers of the app's own events, leaving out `$firstLaunch`.
    private func sequences(_ sink: CollectingSink) -> [Int] {
        sink.received.filter { !$0.name.hasPrefix("$") }.map(\.eventSequence)
    }

    func testSequenceMonotonic() {
        let sink = CollectingSink()
        let core = makeCore(store: InMemoryStore(), sink: sink)
        core.start(apiKey: "k")

        core.record(type: .system, name: "saveSucceeded")
        core.record(type: .system, name: "saveSucceeded")
        core.record(type: .system, name: "saveSucceeded")

        XCTAssertEqual(sequences(sink), [2, 3, 4], "1 went to $firstLaunch")
    }

    func testSequencePersistsAcrossRelaunch() {
        let store = InMemoryStore()

        let sink1 = CollectingSink()
        let core1 = makeCore(store: store, sink: sink1)
        core1.start(apiKey: "k")
        core1.record(type: .system, name: "saveSucceeded")
        XCTAssertEqual(sequences(sink1), [2])

        // New Core, same store: simulates a relaunch.
        let sink2 = CollectingSink()
        let core2 = makeCore(store: store, sink: sink2)
        core2.start(apiKey: "k")
        core2.record(type: .system, name: "saveSucceeded")

        XCTAssertEqual(sequences(sink2), [3], "sequence continues across launches")
        XCTAssertEqual(store.string(forKey: Keys.installID), "id-1", "install id persisted too")
    }

    func testSequenceResetsAfterDeleteData() {
        let sink = CollectingSink()
        let core = makeCore(store: InMemoryStore(), sink: sink)

        core.start(apiKey: "k")
        core.deleteData()
        core.start(apiKey: "k")
        core.record(type: .system, name: "saveSucceeded")

        XCTAssertEqual(sequences(sink), [2], "fresh subject restarts the sequence")
    }
}
