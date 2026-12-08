import XCTest
@testable import Wake

final class PurchaseTests: XCTestCase {

    private let purchased = Date(timeIntervalSince1970: 1_790_000_000.123)

    private func facts(
        id: String = "2000000123456789",
        price: Double? = 0,
        offer: String? = "introductory",
        expiresAt: Date? = nil,
        isSandbox: Bool = false
    ) -> PurchaseFacts {
        PurchaseFacts(
            transactionID: id, originalTransactionID: "2000000100000000", productID: "yearly",
            productType: "auto_renewable", price: price, currency: "EUR", offer: offer,
            quantity: 1, purchaseDate: purchased, expiresAt: expiresAt, isSandbox: isSandbox
        )
    }

    private func makeCore(store: InMemoryStore = InMemoryStore(), sink: CollectingSink) -> Wake.Core {
        Wake.Core(store: store, clock: ManualClock(date: purchased), sink: sink, uuid: CountingUUID().next)
    }

    private func decoded(_ json: String?) throws -> [String: Any] {
        let data = try XCTUnwrap(json?.data(using: .utf8))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: Facts

    func testTheEventIDIsTheSameForTheSameTransaction() {
        XCTAssertEqual(facts().eventID, facts().eventID)
        XCTAssertNotEqual(facts().eventID, facts(id: "2000000123456790").eventID)
    }

    func testTheEventIDBeginsWithThePurchasesTime() {
        let id = facts().eventID
        XCTAssertNotNil(UUID(uuidString: id))
        XCTAssertEqual(Array(id)[14], "7", "version 7")
        let milliseconds = String(UInt64((purchased.timeIntervalSince1970 * 1000).rounded()), radix: 16)
        let prefix = id.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
        XCTAssertEqual(prefix, String(repeating: "0", count: 12 - milliseconds.count) + milliseconds)
    }

    func testPropertiesCarryWhatWasBoughtAndPaid() throws {
        let values = try decoded(facts().properties)
        XCTAssertEqual(values["transaction_id"] as? String, "2000000123456789")
        XCTAssertEqual(values["original_transaction_id"] as? String, "2000000100000000")
        XCTAssertEqual(values["product_id"] as? String, "yearly")
        XCTAssertEqual(values["product_type"] as? String, "auto_renewable")
        XCTAssertEqual(values["price"] as? Double, 0)
        XCTAssertEqual(values["currency"] as? String, "EUR")
        XCTAssertEqual(values["offer"] as? String, "introductory")
        XCTAssertEqual(values["quantity"] as? Int, 1)
    }

    func testAMissingPriceOrOfferIsLeftOut() throws {
        let values = try decoded(facts(price: nil, offer: nil).properties)
        XCTAssertNil(values["price"])
        XCTAssertNil(values["offer"])
        XCTAssertNil(values["expires_at"], "not a subscription")
    }

    func testASubscriptionSaysWhenItsPeriodEndsInMilliseconds() throws {
        let values = try decoded(facts(expiresAt: Date(timeIntervalSince1970: 1_790_604_800.5)).properties)
        XCTAssertEqual(values["expires_at"] as? String, "2026-09-28T14:13:20.500Z")
    }

    // MARK: Logging

    func testAPurchaseLogsAPurchaseEvent() throws {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k")

        core.logPurchase(facts(isSandbox: true), intent: nil)

        let event = try XCTUnwrap(sink.received.last)
        XCTAssertEqual(event.name, "$purchase")
        XCTAssertEqual(event.type, .system)
        XCTAssertEqual(event.eventID, facts().eventID)
        XCTAssertTrue(event.isSandbox, "from the transaction")
        XCTAssertEqual(try decoded(event.properties)["product_id"] as? String, "yearly")
    }

    func testTheSameTransactionLogsOnce() {
        let sink = CollectingSink()
        let store = InMemoryStore()
        let core = makeCore(store: store, sink: sink)
        core.start(apiKey: "k")

        core.logPurchase(facts(), intent: nil)
        core.logPurchase(facts(), intent: nil)
        let relaunched = makeCore(store: store, sink: sink)
        relaunched.start(apiKey: "k")
        relaunched.logPurchase(facts(), intent: nil)

        XCTAssertEqual(sink.received.filter { $0.name == "$purchase" }.count, 1)
    }

    func testOnlyTheLatestTransactionsAreRemembered() {
        let store = InMemoryStore()
        let logged = LoggedTransactions(store: store)
        for n in 0...LoggedTransactions.limit { XCTAssertTrue(logged.insert("t\(n)")) }

        XCTAssertTrue(logged.insert("t0"), "the oldest dropped off")
        XCTAssertFalse(logged.insert("t\(LoggedTransactions.limit)"))
    }

    func testAPurchaseEndsAnExperience() throws {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k")
        core.log(TestView.recipeDetail, type: .view, nameSuffix: "Appeared", intent: .start("paywall"))

        core.logPurchase(facts(), intent: .end("paywall"))

        let event = try XCTUnwrap(sink.received.last)
        XCTAssertEqual(event.stamp.experience, "paywall")
        XCTAssertEqual(event.stamp.mark, .end)
    }

    func testAPurchaseStartsAnExperience() throws {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k")

        core.logPurchase(facts(), intent: .start("cooking"))

        let event = try XCTUnwrap(sink.received.last)
        XCTAssertEqual(event.stamp.experience, "cooking")
        XCTAssertEqual(event.stamp.mark, .start)
    }

    func testAPurchaseInsideAnExperienceLeavesItOpen() throws {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k")
        core.log(TestView.recipeDetail, type: .view, nameSuffix: "Appeared", intent: .start("paywall"))

        core.logPurchase(facts(), intent: nil)
        core.log(TestInteraction.finishCookingTapped, type: .interaction)

        XCTAssertEqual(sink.received.last?.stamp.experience, "paywall", "still open after the purchase")
        let purchase = try XCTUnwrap(sink.received.first { $0.name == "$purchase" })
        XCTAssertEqual(purchase.stamp.experience, "paywall")
        XCTAssertNil(purchase.stamp.mark)
    }

    func testNothingIsLoggedBeforeStart() {
        let sink = CollectingSink()
        let store = InMemoryStore()
        makeCore(store: store, sink: sink).logPurchase(facts(), intent: nil)

        XCTAssertTrue(sink.received.isEmpty)
        XCTAssertNil(store.string(forKey: Keys.loggedTransactions), "so it's logged once Wake starts")
    }

    func testDeletingDataForgetsTheTransactions() {
        let store = InMemoryStore()
        let core = makeCore(store: store, sink: CollectingSink())
        core.start(apiKey: "k")
        core.logPurchase(facts(), intent: nil)

        core.deleteData()

        XCTAssertNil(store.string(forKey: Keys.loggedTransactions))
    }
}
