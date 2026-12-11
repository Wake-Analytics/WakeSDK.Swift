import XCTest
import Foundation
@testable import Wake

final class WireTests: XCTestCase {

    private func json(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private func firstEvent(_ envelope: Wake.Envelope) throws -> [String: Any] {
        let body = try Wire.eventsBody(installID: "inst-1", sdkVersion: "0.1.0", events: [BufferedEvent(envelope)])
        return try XCTUnwrap((json(body)["events"] as? [[String: Any]])?.first)
    }

    func testEventsBodyShape() throws {
        let data = try Wire.eventsBody(
            installID: "inst-1", sdkVersion: "0.1.0", events: [makeBufferedEvent(id: "e1")],
            sentAt: Date(timeIntervalSince1970: 2.25)
        )
        let obj = json(data)
        XCTAssertEqual(obj["install_id"] as? String, "inst-1")
        XCTAssertEqual(obj["sdk"] as? String, "swift")
        XCTAssertEqual(obj["sdk_version"] as? String, "0.1.0")
        XCTAssertEqual(obj["sent_at"] as? String, "1970-01-01T00:00:02.250Z", "this device's clock as the upload leaves")
        XCTAssertEqual(Set(obj.keys), ["install_id", "sdk", "sdk_version", "sent_at", "events"],
                       "the batch carries these five and nothing else")
    }

    // Field for field what ingest's validation reads.
    func testEveryField() throws {
        let e = try firstEvent(Wake.Envelope(
            eventID: "e1", type: .view, name: "tipsAppeared", properties: #"{"source":"menu","count":2,"on":true}"#,
            time: Date(timeIntervalSince1970: 1.5), screenTime: 42.5, eventSequence: 7, sdkVersion: "0.1.0",
            stamp: .init(experience: "tips", experienceID: "x44", parentID: "x812", mark: .start),
            state: #"{"saved_recipes":12}"#, sessionID: "s1", isSandbox: true, osVersion: "18.2.0",
            appVersion: "3.4.1", dictionaryRevision: 12, platform: "ios", device: "iPhone16,2", deviceType: "phone", screenWidth: 430,
            locale: "en-US", country: "US"
        ))

        XCTAssertEqual(e["event_id"] as? String, "e1")
        XCTAssertEqual(e["type"] as? String, "view")
        XCTAssertEqual(e["name"] as? String, "tipsAppeared")
        XCTAssertEqual(e["time"] as? String, "1970-01-01T00:00:01.500Z", "keeps milliseconds")
        XCTAssertEqual(e["screen_time"] as? Double, 42.5)
        XCTAssertEqual(e["event_sequence"] as? Int, 7)
        XCTAssertEqual(e["is_sandbox"] as? Bool, true)
        XCTAssertEqual(e["experience"] as? String, "tips")
        XCTAssertEqual(e["experience_id"] as? String, "x44")
        XCTAssertEqual(e["parent_id"] as? String, "x812")
        XCTAssertEqual(e["mark"] as? String, "start")
        XCTAssertEqual(e["session_id"] as? String, "s1")
        XCTAssertEqual(e["os_version"] as? String, "18.2.0")
        XCTAssertEqual(e["app_version"] as? String, "3.4.1")
        XCTAssertEqual(e["dictionary_revision"] as? Int, 12)
        XCTAssertEqual(e["platform"] as? String, "ios")
        XCTAssertEqual(e["device"] as? String, "iPhone16,2")
        XCTAssertEqual(e["device_type"] as? String, "phone")
        XCTAssertEqual(e["screen_width"] as? Int, 430)
        XCTAssertEqual(e["locale"] as? String, "en-US")
        XCTAssertEqual(e["country"] as? String, "US")

        let properties = e["properties"] as? [String: Any]
        XCTAssertEqual(properties?["source"] as? String, "menu")
        XCTAssertEqual(properties?["count"] as? Int, 2)   // a number, not text
        XCTAssertEqual(properties?["on"] as? Bool, true)  // a real bool
        XCTAssertEqual((e["state"] as? [String: Any])?["saved_recipes"] as? Int, 12)
    }

    func testAbsentFieldsAreLeftOut() throws {
        let e = try firstEvent(makeEnvelope(id: "e2"))
        for key in ["experience", "experience_id", "parent_id", "mark", "properties", "state",
                    "session_id", "dictionary_revision", "platform", "device", "device_type", "screen_width", "locale", "country"] {
            XCTAssertNil(e[key], "\(key) omitted when nil")
        }
    }

    func testErasureBodyShape() throws {
        XCTAssertEqual(json(try Wire.erasureBody(installID: "inst-9"))["install_id"] as? String, "inst-9")
    }
}

final class BackoffTests: XCTestCase {

    func testClassify() {
        XCTAssertEqual(HTTPPolicy.classify(200), .success)
        XCTAssertEqual(HTTPPolicy.classify(204), .success)
        XCTAssertEqual(HTTPPolicy.classify(429), .retry)
        XCTAssertEqual(HTTPPolicy.classify(503), .retry)
        XCTAssertEqual(HTTPPolicy.classify(408), .retry)
        XCTAssertEqual(HTTPPolicy.classify(401), .hold)
        XCTAssertEqual(HTTPPolicy.classify(403), .hold)
        XCTAssertEqual(HTTPPolicy.classify(400), .dropPermanent)
        XCTAssertEqual(HTTPPolicy.classify(413), .dropPermanent)
        XCTAssertEqual(HTTPPolicy.classify(422), .dropPermanent)
    }

    func testDelayMonotonicAndCapped() {
        let b = Backoff(base: 1, cap: 300)
        XCTAssertEqual(b.delay(forAttempt: 0), 0)
        XCTAssertEqual(b.delay(forAttempt: 1), 1)
        XCTAssertEqual(b.delay(forAttempt: 2), 2)
        XCTAssertEqual(b.delay(forAttempt: 3), 4)
        XCTAssertEqual(b.delay(forAttempt: 100), 300, "capped")
    }
}
