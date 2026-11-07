import XCTest
import Foundation
@testable import Wake

final class UploaderTests: XCTestCase {

    private func makeUploader(
        http: MockHTTPClient,
        buffer: InMemoryEventBuffer = InMemoryEventBuffer(),
        store: InMemoryStore = InMemoryStore(),
        batchLimit: Int = 100
    ) -> Uploader {
        Uploader(buffer: buffer, http: http, store: store, baseURL: URL(string: "https://x.test")!, batchLimit: batchLimit)
    }

    // MARK: Events

    func testSuccessRemovesBatch() async {
        let buffer = InMemoryEventBuffer()
        buffer.append(makeBufferedEvent(id: "a"))
        buffer.append(makeBufferedEvent(id: "b"))
        let http = MockHTTPClient(status: 200)
        let uploader = makeUploader(http: http, buffer: buffer)
        await uploader.configure(apiKey: "k", installID: "i")

        let outcome = await uploader.flush()

        XCTAssertEqual(outcome, .sent(2))
        XCTAssertEqual(buffer.count, 0)
        XCTAssertEqual(http.requests(matching: "v1/events").count, 1)
    }

    func testServerErrorRetains() async {
        let buffer = InMemoryEventBuffer()
        buffer.append(makeBufferedEvent(id: "a"))
        let uploader = makeUploader(http: MockHTTPClient(status: 503), buffer: buffer)
        await uploader.configure(apiKey: "k", installID: "i")

        let outcome = await uploader.flush()
        XCTAssertEqual(outcome, .retained)
        XCTAssertEqual(buffer.count, 1, "kept for retry")
        let delay = await uploader.pendingDelay
        XCTAssertEqual(delay, 1, "one transient failure → base backoff")
    }

    func testRateLimitRetains() async {
        let buffer = InMemoryEventBuffer()
        buffer.append(makeBufferedEvent(id: "a"))
        let uploader = makeUploader(http: MockHTTPClient(status: 429), buffer: buffer)
        await uploader.configure(apiKey: "k", installID: "i")
        let outcome = await uploader.flush()
        XCTAssertEqual(outcome, .retained)
        XCTAssertEqual(buffer.count, 1)
    }

    func testNetworkErrorRetains() async {
        let buffer = InMemoryEventBuffer()
        buffer.append(makeBufferedEvent(id: "a"))
        let http = MockHTTPClient(responder: { _ in .failure(MockNetworkError()) })
        let uploader = makeUploader(http: http, buffer: buffer)
        await uploader.configure(apiKey: "k", installID: "i")
        let outcome = await uploader.flush()
        XCTAssertEqual(outcome, .retained)
        XCTAssertEqual(buffer.count, 1)
    }

    func testAuthFailureHoldsUntilRestart() async {
        let buffer = InMemoryEventBuffer()
        buffer.append(makeBufferedEvent(id: "a"))
        let uploader = makeUploader(http: MockHTTPClient(status: 401), buffer: buffer)
        await uploader.configure(apiKey: "k", installID: "i")

        let held = await uploader.flush()
        XCTAssertEqual(held, .held)
        XCTAssertEqual(buffer.count, 1, "not dropped")
        let next = await uploader.flush()
        XCTAssertEqual(next, .notConfigured, "stops flushing until reconfigure")
    }

    func testPermanentRejectionDrops() async {
        let buffer = InMemoryEventBuffer()
        buffer.append(makeBufferedEvent(id: "a"))
        let uploader = makeUploader(http: MockHTTPClient(status: 422), buffer: buffer)
        await uploader.configure(apiKey: "k", installID: "i")

        let outcome = await uploader.flush()
        XCTAssertEqual(outcome, .dropped(1))
        XCTAssertEqual(buffer.count, 0, "removed so it can't poison the queue")
    }

    func testNoOpWhenNotConfigured() async {
        let buffer = InMemoryEventBuffer()
        buffer.append(makeBufferedEvent(id: "a"))
        let uploader = makeUploader(http: MockHTTPClient(status: 200), buffer: buffer)
        let outcome = await uploader.flush()
        XCTAssertEqual(outcome, .notConfigured)
    }

    func testEmptyBuffer() async {
        let uploader = makeUploader(http: MockHTTPClient(status: 200))
        await uploader.configure(apiKey: "k", installID: "i")
        let outcome = await uploader.flush()
        XCTAssertEqual(outcome, .empty)
    }

    // MARK: Backoff

    func testAFailureWaitsOutTheDelay() async {
        let t0 = Date(timeIntervalSince1970: 1000)
        let buffer = InMemoryEventBuffer()
        buffer.append(makeBufferedEvent(id: "a"))
        let http = MockHTTPClient(status: 503)
        let uploader = makeUploader(http: http, buffer: buffer)
        await uploader.configure(apiKey: "k", installID: "i")

        let first = await uploader.flush(now: t0)
        XCTAssertEqual(first, .retained)

        let tooSoon = await uploader.flush(now: t0.addingTimeInterval(0.5))
        XCTAssertEqual(tooSoon, .backingOff)
        XCTAssertEqual(http.requests.count, 1, "no request while backing off")

        let later = await uploader.flush(now: t0.addingTimeInterval(1))
        XCTAssertEqual(later, .retained)
        XCTAssertEqual(http.requests.count, 2)
    }

    func testTheDelayGrowsWithEachFailure() async {
        let t0 = Date(timeIntervalSince1970: 1000)
        let buffer = InMemoryEventBuffer()
        buffer.append(makeBufferedEvent(id: "a"))
        let uploader = makeUploader(http: MockHTTPClient(status: 503), buffer: buffer)
        await uploader.configure(apiKey: "k", installID: "i")

        _ = await uploader.flush(now: t0)
        _ = await uploader.flush(now: t0.addingTimeInterval(1))

        let tooSoon = await uploader.flush(now: t0.addingTimeInterval(2.5))
        XCTAssertEqual(tooSoon, .backingOff, "the second delay is 2s, so not until 3s")
    }

    func testForcingIgnoresTheDelay() async {
        let t0 = Date(timeIntervalSince1970: 1000)
        let buffer = InMemoryEventBuffer()
        buffer.append(makeBufferedEvent(id: "a"))
        let http = MockHTTPClient(status: 503)
        let uploader = makeUploader(http: http, buffer: buffer)
        await uploader.configure(apiKey: "k", installID: "i")

        _ = await uploader.flush(now: t0)
        let forced = await uploader.flush(now: t0, force: true)

        XCTAssertEqual(forced, .retained)
        XCTAssertEqual(http.requests.count, 2, "the last chance before suspension still tries")
    }

    func testSuccessClearsTheDelay() async {
        let t0 = Date(timeIntervalSince1970: 1000)
        let buffer = InMemoryEventBuffer()
        buffer.append(makeBufferedEvent(id: "a"))
        let uploader = makeUploader(http: MockHTTPClient(status: 200), buffer: buffer)
        await uploader.configure(apiKey: "k", installID: "i")

        _ = await uploader.flush(now: t0)
        buffer.append(makeBufferedEvent(id: "b"))
        let next = await uploader.flush(now: t0)

        XCTAssertEqual(next, .sent(1))
    }

    // MARK: Draining

    func testDrainSendsEveryFullBatch() async {
        let buffer = InMemoryEventBuffer()
        for i in 0..<25 { buffer.append(makeBufferedEvent(id: "e\(i)")) }
        let http = MockHTTPClient(status: 200)
        let uploader = makeUploader(http: http, buffer: buffer, batchLimit: 10)
        await uploader.configure(apiKey: "k", installID: "i")

        await uploader.drain()

        XCTAssertEqual(buffer.count, 0)
        XCTAssertEqual(http.requests.count, 3)
    }

    func testDrainStopsAtAFailure() async {
        let buffer = InMemoryEventBuffer()
        for i in 0..<25 { buffer.append(makeBufferedEvent(id: "e\(i)")) }
        let http = MockHTTPClient(status: 503)
        let uploader = makeUploader(http: http, buffer: buffer, batchLimit: 10)
        await uploader.configure(apiKey: "k", installID: "i")

        await uploader.drain()

        XCTAssertEqual(buffer.count, 25)
        XCTAssertEqual(http.requests.count, 1)
    }

    // MARK: Erasure

    func testErasureDrainsAndClears() async {
        let http = MockHTTPClient(status: 200)
        let store = InMemoryStore()
        store.set("inst-erase", forKey: Keys.pendingErasureID)
        let uploader = makeUploader(http: http, store: store)
        await uploader.configure(apiKey: "k", installID: "i")

        await uploader.drainErasure()

        XCTAssertEqual(http.requests(matching: "v1/erasure").count, 1)
        XCTAssertNil(store.string(forKey: Keys.pendingErasureID), "cleared on success")
    }

    func testErasureKeptOnFailure() async {
        let http = MockHTTPClient(status: 503)
        let store = InMemoryStore()
        store.set("inst-erase", forKey: Keys.pendingErasureID)
        let uploader = makeUploader(http: http, store: store)
        await uploader.configure(apiKey: "k", installID: "i")

        await uploader.drainErasure()

        XCTAssertEqual(store.string(forKey: Keys.pendingErasureID), "inst-erase", "retried later")
    }
}
