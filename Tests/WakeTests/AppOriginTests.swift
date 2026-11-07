import XCTest
@testable import Wake

/// Where a subject came from: the `original_download_ts` on `$firstLaunch` when StoreKit
/// can say when the app was first bought, and the sanitizing that keeps a placeholder date
/// from being reported as a decades-old origin.
final class AppOriginTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1000)

    private func makeCore(
        store: InMemoryStore,
        sink: EventSink,
        appOrigin: AppOriginSource?
    ) -> Wake.Core {
        let clock = ManualClock(date: t0)
        return Wake.Core(
            store: store, clock: clock, sink: sink,
            sessions: SessionManager(store: store, uuid: { UUID().uuidString }),
            appOrigin: appOrigin, uuid: CountingUUID().next
        )
    }

    func testFirstLaunchCarriesOriginWhenKnown() throws {
        let origin = Date(timeIntervalSince1970: 500)
        let firstLaunch = expectation(description: "first launch recorded")
        let sink = ClosureSink { if $0.name == "$firstLaunch" { firstLaunch.fulfill() } }

        let core = makeCore(store: InMemoryStore(), sink: sink, appOrigin: StubAppOrigin(date: origin))
        core.start(apiKey: "k")

        wait(for: [firstLaunch], timeout: 2)
        let properties = try XCTUnwrap(sink.received.first?.properties)
        let values = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(properties.utf8)) as? [String: String])
        XCTAssertEqual(values["original_download_ts"], ISO8601DateFormatter().string(from: origin))
    }

    func testFirstLaunchOmitsOriginWhenUnknown() {
        let firstLaunch = expectation(description: "first launch recorded")
        let sink = ClosureSink { if $0.name == "$firstLaunch" { firstLaunch.fulfill() } }

        let core = makeCore(store: InMemoryStore(), sink: sink, appOrigin: StubAppOrigin(date: nil))
        core.start(apiKey: "k")

        wait(for: [firstLaunch], timeout: 2)
        XCTAssertNil(sink.received.first?.properties, "unknown origin is absent, never zero")
    }

#if canImport(StoreKit)
    // SystemAppOrigin sanitizes StoreKit's originalPurchaseDate: the Simulator /
    // StoreKit-testing epoch placeholder (1970) is a non-date and must map to unknown,
    // not ship as a decades-old origin. A genuine date passes through untouched.
    func testSystemOriginRejectsPreAppStorePlaceholders() {
        XCTAssertNil(SystemAppOrigin.sanitize(Date(timeIntervalSince1970: 0)), "epoch is a placeholder")
        XCTAssertNil(SystemAppOrigin.sanitize(Date(timeIntervalSince1970: 500)), "1970 is a placeholder")
        XCTAssertNil(SystemAppOrigin.sanitize(nil), "missing stays missing")
        XCTAssertNil(
            SystemAppOrigin.sanitize(SystemAppOrigin.appStoreEpoch.addingTimeInterval(-86_400)),
            "the day before the App Store opened is not a real download"
        )
    }

    func testSystemOriginKeepsRealDates() {
        let real = Date(timeIntervalSince1970: 1_700_000_000) // 2023
        XCTAssertEqual(SystemAppOrigin.sanitize(real), real)
        XCTAssertEqual(
            SystemAppOrigin.sanitize(SystemAppOrigin.appStoreEpoch), SystemAppOrigin.appStoreEpoch,
            "the boundary itself is a valid date"
        )
    }
#endif

    func testOriginOnlyOnFreshInstall() async throws {
        let store = InMemoryStore()
        let sink1 = CollectingSink()
        makeCore(store: store, sink: sink1, appOrigin: StubAppOrigin(date: t0)).start(apiKey: "k")

        let sink2 = CollectingSink()
        makeCore(store: store, sink: sink2, appOrigin: StubAppOrigin(date: t0)).start(apiKey: "k")

        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertFalse(sink2.received.contains { $0.name == "$firstLaunch" })
    }
}
