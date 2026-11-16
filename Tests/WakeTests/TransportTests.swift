import XCTest
import Foundation
@testable import Wake

final class TransportTests: XCTestCase {

    private func makeTransport(
        http: MockHTTPClient,
        buffer: InMemoryEventBuffer,
        coalesceInterval: TimeInterval,
        batchThreshold: Int
    ) async -> Transport {
        let uploader = Uploader(
            buffer: buffer, http: http, store: InMemoryStore(),
            baseURL: URL(string: "https://x.test")!
        )
        await uploader.configure(apiKey: "k", installID: "i")
        return Transport(
            buffer: buffer, uploader: uploader,
            coalesceInterval: coalesceInterval, batchThreshold: batchThreshold
        )
    }

    private func eventRequests(_ http: MockHTTPClient) -> Int {
        http.requests(matching: "v1/events").count
    }

    func testBurstBecomesOneRequest() async throws {
        let http = MockHTTPClient(status: 200)
        let buffer = InMemoryEventBuffer()
        let transport = await makeTransport(
            http: http, buffer: buffer, coalesceInterval: 0.2, batchThreshold: 20
        )

        for i in 1...5 { transport.receive(makeEnvelope(id: "e\(i)", seq: i)) }
        XCTAssertEqual(eventRequests(http), 0, "nothing leaves inside the coalescing window")

        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(eventRequests(http), 1, "the burst is one POST, not five")
        XCTAssertEqual(buffer.count, 0, "and it carried every event")
    }

    func testFullBatchDoesNotWaitForTheWindow() async throws {
        let http = MockHTTPClient(status: 200)
        let buffer = InMemoryEventBuffer()
        let transport = await makeTransport(
            http: http, buffer: buffer, coalesceInterval: 60, batchThreshold: 3
        )

        for i in 1...3 { transport.receive(makeEnvelope(id: "e\(i)", seq: i)) }

        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(eventRequests(http), 1, "the threshold flushes ahead of the window")
        XCTAssertEqual(buffer.count, 0)
    }

    func testExplicitFlushSendsImmediately() async throws {
        let http = MockHTTPClient(status: 200)
        let buffer = InMemoryEventBuffer()
        let transport = await makeTransport(
            http: http, buffer: buffer, coalesceInterval: 60, batchThreshold: 20
        )

        transport.receive(makeEnvelope(id: "e1"))
        transport.flush()

        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(eventRequests(http), 1, "backgrounding does not wait out the window")
        XCTAssertEqual(buffer.count, 0)
    }

    func testExplicitFlushIgnoresBackoff() async throws {
        let http = MockHTTPClient(status: 503)
        let buffer = InMemoryEventBuffer()
        let transport = await makeTransport(
            http: http, buffer: buffer, coalesceInterval: 60, batchThreshold: 20
        )
        buffer.append(makeBufferedEvent(id: "e1"))
        _ = await transport.uploader.flush()

        transport.flush()

        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(eventRequests(http), 2)
    }

    func testWindowReopensForLaterEvents() async throws {
        let http = MockHTTPClient(status: 200)
        let buffer = InMemoryEventBuffer()
        let transport = await makeTransport(
            http: http, buffer: buffer, coalesceInterval: 0.2, batchThreshold: 20
        )

        transport.receive(makeEnvelope(id: "e1"))
        try await Task.sleep(nanoseconds: 600_000_000)
        transport.receive(makeEnvelope(id: "e2", seq: 2))
        try await Task.sleep(nanoseconds: 600_000_000)

        XCTAssertEqual(eventRequests(http), 2, "a second burst opens a new window")
        XCTAssertEqual(buffer.count, 0)
    }

    func testARetriedUploadCarriesTheSameExperienceValues() async throws {
        // Copies of an event merge only if the columns they sort by match.
        let http = MockHTTPClient(status: 503)
        let buffer = InMemoryEventBuffer()
        let transport = await makeTransport(
            http: http, buffer: buffer, coalesceInterval: 60, batchThreshold: 20
        )
        transport.receive(makeEnvelope(
            id: "e1", stamp: .init(experience: "cooking", experienceID: "x1", mark: .start)
        ))

        transport.flush()
        try await Task.sleep(nanoseconds: 300_000_000)
        transport.flush()
        try await Task.sleep(nanoseconds: 300_000_000)

        let bodies = http.requests(matching: "v1/events").compactMap(\.body)
        XCTAssertEqual(bodies.count, 2)
        // Compared as JSON, because a dictionary's keys can serialize in any order.
        let parsed = try bodies.map { try XCTUnwrap(JSONSerialization.jsonObject(with: $0) as? NSDictionary) }
        // Each upload says when it left, so only that differs between the two.
        let events = try parsed.map { try XCTUnwrap($0["events"] as? NSArray) }
        XCTAssertEqual(events.first, events.last, "the same values both times")
        XCTAssertNotEqual(parsed.first?["sent_at"] as? String, parsed.last?["sent_at"] as? String, "each upload has its own sending time")
    }
}
