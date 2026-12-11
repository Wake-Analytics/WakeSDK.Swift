import XCTest
import os
@testable @_spi(Wrapper) import Wake

/// A wrapping package, like React Native's, logging by name.
final class WrapperTests: XCTestCase {

    private func startedCore(_ sink: CollectingSink) -> Wake.Core {
        let store = InMemoryStore()
        let core = Wake.Core(store: store, clock: ManualClock(date: Date(timeIntervalSince1970: 1_000)), sink: sink, uuid: CountingUUID().next)
        core.start(apiKey: "k")
        return core
    }

    func testAnEventLoggedByNameKeepsItsNameAndSnakeCasesItsLabels() throws {
        let sink = CollectingSink()
        let core = startedCore(sink)

        core.log(named: "plantWatered", values: ["litresPoured": 0.5, "isFirst": true, "tags": ["a", "b"]], type: .interaction, intent: .start("watering"))
        core.log(named: "wateringFinished", values: [:], type: .system, intent: .end("watering"))

        let rows = sink.received.filter { !$0.name.hasPrefix("$") }
        XCTAssertEqual(rows.map(\.name), ["plantWatered", "wateringFinished"])
        XCTAssertEqual(rows.map(\.type), [.interaction, .system])
        XCTAssertEqual(rows.map(\.stamp.mark), [.start, .end])
        XCTAssertEqual(rows.map(\.stamp.experience), ["watering", "watering"])
        let properties = try JSONSerialization.jsonObject(with: Data(try XCTUnwrap(rows[0].properties).utf8)) as? [String: Any]
        XCTAssertEqual(properties?["litres_poured"] as? Double, 0.5)
        XCTAssertEqual(properties?["is_first"] as? Bool, true)
        XCTAssertEqual(properties?["tags"] as? [String], ["a", "b"])
        XCTAssertNil(rows[1].properties)
    }

    func testANonFiniteNumberIsDroppedAndTheEventKept() throws {
        let sink = CollectingSink()
        startedCore(sink).log(named: "timerStopped", values: ["seconds": Double.nan, "laps": 3], type: .interaction, intent: nil)

        let row = try XCTUnwrap(sink.received.last)
        XCTAssertEqual(row.name, "timerStopped")
        XCTAssertEqual(row.properties, #"{"laps":3}"#)
    }

    func testANameStartingWithADollarOrEmptyIsRefused() {
        let sink = CollectingSink()
        let core = startedCore(sink)
        let before = sink.received.count

        core.log(named: "$purchase", values: [:], type: .system, intent: nil)
        core.log(named: "", values: [:], type: .system, intent: nil)

        XCTAssertEqual(sink.received.count, before)
    }

    func testStateGivenAsASnapshotGoesOnEventsFromAnyThread() {
        let sink = CollectingSink()
        let core = startedCore(sink)
        core.setStateSnapshot(EventReader.readState(values: ["savedPlants": 4]))

        let logged = expectation(description: "logged off the main thread")
        DispatchQueue.global().async {
            core.log(named: "repotStarted", values: [:], type: .interaction, intent: .start("repotting"))
            logged.fulfill()
        }
        wait(for: [logged], timeout: 2)

        XCTAssertEqual(sink.received.last?.state, #"{"saved_plants":4}"#)
    }

    func testUploadsNameTheWrappingPackage() async throws {
        defer { PackageIdentity.shared.set(.init(name: Wake.sdk, version: Wake.sdkVersion)) }
        Wake.setWrapper(name: "react-native", version: "0.1.0")

        let buffer = InMemoryEventBuffer()
        buffer.append(makeBufferedEvent(id: "a"))
        let http = MockHTTPClient(status: 200)
        let uploader = Uploader(buffer: buffer, http: http, store: InMemoryStore(), baseURL: URL(string: "https://x.test")!)
        await uploader.configure(apiKey: "k", installID: "i")
        _ = await uploader.flush()

        let body = try XCTUnwrap(http.requests(matching: "v1/events").first?.body)
        let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        XCTAssertEqual(json?["sdk"] as? String, "react-native")
        XCTAssertEqual(json?["sdk_version"] as? String, "0.1.0")
    }
}

/// A wrapping package showing the SDK's messages in its own console.
final class WrapperLogHandlerTests: XCTestCase {

    override func tearDown() {
        Diag.setForward(nil)
        super.tearDown()
    }

    func testTheLogHandlerGetsEachMessageWithItsLevel() {
        let received = OSAllocatedUnfairLock<[String]>(initialState: [])
        Wake.setLogHandler { level, message in received.withLock { $0.append("\(level): \(message)") } }

        Diag.error("a mistake")
        Diag.debug("not shown at the error level")

        XCTAssertEqual(received.withLock { $0 }, ["error: a mistake"])
    }

    func testATestBuildStartedWithoutADictionaryRevisionSaysSo() {
        let received = OSAllocatedUnfairLock<[String]>(initialState: [])
        Wake.setLogHandler { _, message in received.withLock { $0.append(message) } }
        let core = { Wake.Core(store: InMemoryStore(), clock: ManualClock(date: Date(timeIntervalSince1970: 1_000)), sink: CollectingSink()) }

        core().start(apiKey: "k", isTestBuild: true)
        core().start(apiKey: "k", dictionaryRevision: 0, isTestBuild: true)
        core().start(apiKey: "k", dictionaryRevision: 4, isTestBuild: true)
        core().start(apiKey: "k", isTestBuild: false)

        XCTAssertEqual(received.withLock { $0 }, [Wake.Core.noRevisionMessage, Wake.Core.noRevisionMessage],
                       "only test builds with no revision, never an App Store build")
    }
}
