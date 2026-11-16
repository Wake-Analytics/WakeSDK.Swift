import XCTest
import Foundation
@testable import Wake

final class EventBufferTests: XCTestCase {

    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("waketest-\(UUID().uuidString)")
            .appendingPathComponent("events.jsonl")
    }

    func testAppendPeekRemove() {
        let buffer = FileEventBuffer(fileURL: tempURL())
        buffer.append(makeBufferedEvent(id: "a", seq: 1))
        buffer.append(makeBufferedEvent(id: "b", seq: 2))
        buffer.append(makeBufferedEvent(id: "c", seq: 3))

        XCTAssertEqual(buffer.count, 3)
        XCTAssertEqual(buffer.peek(limit: 2).map(\.eventID), ["a", "b"], "FIFO, limited")

        buffer.remove(ids: ["a", "b"])
        XCTAssertEqual(buffer.peek(limit: 10).map(\.eventID), ["c"])
    }

    func testRemoveStopsAtTheFirstEventNotInTheList() {
        let buffer = FileEventBuffer(fileURL: tempURL())
        buffer.append(makeBufferedEvent(id: "a"))
        buffer.append(makeBufferedEvent(id: "b"))
        buffer.append(makeBufferedEvent(id: "c"))

        buffer.remove(ids: ["a", "c"])

        XCTAssertEqual(buffer.peek(limit: 10).map(\.eventID), ["b", "c"], "only ever from the front")
    }

    func testRemovingEverythingEmptiesTheQueue() {
        let url = tempURL()
        let buffer = FileEventBuffer(fileURL: url)
        buffer.append(makeBufferedEvent(id: "a"))

        buffer.remove(ids: ["a"])

        XCTAssertEqual(buffer.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "the file doesn't linger")

        buffer.append(makeBufferedEvent(id: "b"))
        XCTAssertEqual(buffer.peek(limit: 10).map(\.eventID), ["b"])
    }

    func testRemoveAll() {
        let buffer = FileEventBuffer(fileURL: tempURL())
        buffer.append(makeBufferedEvent(id: "a"))
        buffer.append(makeBufferedEvent(id: "b"))
        buffer.remove(ids: ["a"])

        buffer.removeAll()
        XCTAssertEqual(buffer.count, 0)

        buffer.append(makeBufferedEvent(id: "c"))
        XCTAssertEqual(buffer.peek(limit: 10).map(\.eventID), ["c"])
    }

    func testPersistsAcrossInstances() {
        let url = tempURL()
        let first = FileEventBuffer(fileURL: url)
        first.append(makeBufferedEvent(id: "x", name: "saveSucceeded"))
        first.append(makeBufferedEvent(id: "y", name: "syncFailed"))
        first.remove(ids: ["x"])

        // New instance, same file: simulates a relaunch.
        let second = FileEventBuffer(fileURL: url)
        let events = second.peek(limit: 10)
        XCTAssertEqual(events.map(\.eventID), ["y"], "what was acknowledged stays acknowledged")
        XCTAssertEqual(events.first?.name, "syncFailed")
    }

    func testRoundTripKeepsEveryField() {
        let url = tempURL()
        let envelope = Wake.Envelope(
            eventID: "e", type: .view, name: "tipsAppeared", properties: #"{"a":1}"#,
            time: Date(timeIntervalSince1970: 12.5), screenTime: 42.5, eventSequence: 7, sdkVersion: "x",
            stamp: .init(experience: "tips", experienceID: "x2", parentID: "x1", mark: .start),
            state: #"{"b":2}"#, sessionID: "s", isSandbox: true, osVersion: "26.0", appVersion: "2.1",
            platform: "ios", device: "iPhone17,1", deviceType: "phone", screenWidth: 402, locale: "en-US", country: "US"
        )
        FileEventBuffer(fileURL: url).append(BufferedEvent(envelope))

        XCTAssertEqual(FileEventBuffer(fileURL: url).peek(limit: 1).first, BufferedEvent(envelope))
    }

    func testALineTornByACrashIsSkippedAndCantSwallowTheNext() throws {
        let url = tempURL()
        let first = FileEventBuffer(fileURL: url)
        first.append(makeBufferedEvent(id: "a"))

        // Crash partway through writing an event.
        let handle = try FileHandle(forWritingTo: url)
        _ = try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"eventID":"to"#.utf8))
        try handle.close()

        let second = FileEventBuffer(fileURL: url)
        XCTAssertEqual(second.peek(limit: 10).map(\.eventID), ["a"], "a partial last line isn't read")

        second.append(makeBufferedEvent(id: "b"))

        XCTAssertEqual(second.peek(limit: 10).map(\.eventID), ["a", "b"])
        second.remove(ids: ["a", "b"])
        XCTAssertEqual(second.count, 0, "and the torn line doesn't block the queue")
    }

    func testACorruptLineDoesntBlockTheQueue() throws {
        let url = tempURL()
        let buffer = FileEventBuffer(fileURL: url)
        buffer.append(makeBufferedEvent(id: "a"))
        let handle = try FileHandle(forWritingTo: url)
        _ = try handle.seekToEnd()
        try handle.write(contentsOf: Data("not json\n".utf8))
        try handle.close()
        buffer.append(makeBufferedEvent(id: "b"))

        XCTAssertEqual(buffer.peek(limit: 10).map(\.eventID), ["a", "b"])
        buffer.remove(ids: ["a", "b"])
        XCTAssertEqual(buffer.count, 0)
    }

    func testAHeadPastTheEndOfTheFileStartsOver() throws {
        let url = tempURL()
        let buffer = FileEventBuffer(fileURL: url)
        buffer.append(makeBufferedEvent(id: "a"))
        try Data("999999".utf8).write(to: url.appendingPathExtension("head"))

        XCTAssertEqual(buffer.peek(limit: 10).map(\.eventID), ["a"], "a repeat upload merges; a lost event can't be recovered")
    }

    // MARK: The size cap

    func testTheCapDropsTheOldestAndKeepsRecording() {
        let lineSize = (try? JSONEncoder().encode(makeBufferedEvent(id: "e000")).count) ?? 0
        let buffer = FileEventBuffer(fileURL: tempURL(), maxBytes: UInt64(lineSize * 100))

        for i in 0..<300 {
            buffer.append(makeBufferedEvent(id: String(format: "e%03d", i)))
        }

        let kept = buffer.peek(limit: 1000).map(\.eventID)
        XCTAssertLessThanOrEqual(kept.count, 100)
        XCTAssertGreaterThan(kept.count, 50)
        XCTAssertEqual(kept.last, "e299", "the newest always survives")
        XCTAssertNotEqual(kept.first, "e000", "the oldest went")
    }

    func testAnAcknowledgementAfterEvictionDoesntRemoveNewerEvents() {
        let lineSize = (try? JSONEncoder().encode(makeBufferedEvent(id: "e000")).count) ?? 0
        let buffer = FileEventBuffer(fileURL: tempURL(), maxBytes: UInt64(lineSize * 8))
        for i in 0..<8 { buffer.append(makeBufferedEvent(id: String(format: "e%03d", i))) }

        // A batch is in flight when the cap evicts the front of the queue.
        let inFlight = buffer.peek(limit: 2).map(\.eventID)
        for i in 8..<10 { buffer.append(makeBufferedEvent(id: String(format: "e%03d", i))) }
        let front = buffer.peek(limit: 1).first?.eventID
        XCTAssertFalse(inFlight.contains(front ?? ""), "evicted")

        buffer.remove(ids: inFlight)

        XCTAssertEqual(buffer.peek(limit: 1).first?.eventID, front, "nothing newer was removed")
    }

    // MARK: At scale

    func testFiftyThousandEvents() {
        let url = tempURL()
        let buffer = FileEventBuffer(fileURL: url)
        let started = Date()

        for i in 0..<50_000 {
            buffer.append(makeBufferedEvent(id: "e\(i)", seq: i))
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 60, "appending doesn't slow as the queue grows")
        XCTAssertEqual(buffer.count, 50_000)

        // Drain it in upload batches, as a long-offline app would.
        var next = 0
        while true {
            let batch = buffer.peek(limit: 100)
            if batch.isEmpty { break }
            XCTAssertEqual(batch.first?.eventID, "e\(next)")
            next += batch.count
            buffer.remove(ids: batch.map(\.eventID))
        }
        XCTAssertEqual(next, 50_000, "first in, first out, and nothing lost")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testCompactionKeepsWhatRemains() {
        let url = tempURL()
        let buffer = FileEventBuffer(fileURL: url)
        for i in 0..<20_000 { buffer.append(makeBufferedEvent(id: "e\(i)")) }
        let before = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0

        var removed = 0
        while removed < 19_000 {
            let batch = buffer.peek(limit: 100)
            buffer.remove(ids: batch.map(\.eventID))
            removed += batch.count
        }

        let after = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        XCTAssertLessThan(after, before, "consumed lines are reclaimed")
        XCTAssertEqual(buffer.peek(limit: 1).first?.eventID, "e19000")
        XCTAssertEqual(buffer.count, 1000)
    }
}
