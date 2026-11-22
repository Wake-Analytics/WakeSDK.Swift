import XCTest
@testable import Wake

final class EventReaderTests: XCTestCase {

    private func properties(_ event: EventReader.Event?) throws -> [String: Any] {
        let json = try XCTUnwrap(event?.properties)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    func testCaseWithoutValues() {
        XCTAssertEqual(
            EventReader.read(TestInteraction.startTimerTapped),
            EventReader.Event(name: "startTimerTapped", properties: nil)
        )
    }

    func testLabeledValuesBecomeProperties() throws {
        let read = EventReader.read(TestInteraction.unitsPicked(units: "metric"))
        XCTAssertEqual(read?.name, "unitsPicked")
        XCTAssertEqual(try properties(read)["units"] as? String, "metric")
    }

    func testValueTypesSurvive() throws {
        let values = try properties(EventReader.read(TestInteraction.filtered(kindOfDish: "soup", count: 2, active: true)))
        XCTAssertEqual(values["count"] as? Int, 2)
        XCTAssertEqual(values["active"] as? Bool, true)
    }

    func testDecimalsSurvive() throws {
        let values = try properties(EventReader.read(TestSystem.purchaseSucceeded(plan: "yearly", price: 29.99)))
        XCTAssertEqual(values["price"] as? Double, 29.99)
    }

    func testPropertyNamesBecomeSnakeCaseAndEventNamesDont() throws {
        let read = EventReader.read(TestInteraction.filtered(kindOfDish: "soup", count: 2, active: true))
        XCTAssertEqual(read?.name, "filtered")
        XCTAssertEqual(try properties(read)["kind_of_dish"] as? String, "soup")
    }

    func testSnakeCasing() {
        XCTAssertEqual(EventReader.snakeCased("savedRecipes"), "saved_recipes")
        XCTAssertEqual(EventReader.snakeCased("plan"), "plan")
        XCTAssertEqual(EventReader.snakeCased("appURL"), "app_url")
        XCTAssertEqual(EventReader.snakeCased("URLValue"), "url_value")
        XCTAssertEqual(EventReader.snakeCased("already_snake"), "already_snake")
    }

    func testArraysAreKept() throws {
        let values = try properties(EventReader.read(TestInteraction.listed(tags: ["a", "b"])))
        XCTAssertEqual(values["tags"] as? [String], ["a", "b"])
    }

    func testNilValuesAreLeftOut() {
        XCTAssertEqual(EventReader.read(TestInteraction.optional(note: nil))?.properties, nil)
    }

    func testDatesAreReadable() throws {
        let values = try properties(EventReader.read(TestInteraction.dated(at: Date(timeIntervalSince1970: 0))))
        XCTAssertEqual(values["at"] as? String, "1970-01-01T00:00:00Z")
    }

    func testAnUnlabeledValueIsDroppedAndTheEventKept() {
        let read = EventReader.read(TestInteraction.unlabeled("x"))
        XCTAssertEqual(read?.name, "unlabeled")
        XCTAssertNil(read?.properties)
    }

    func testANestedValueIsDroppedAndTheEventKept() {
        let read = EventReader.read(TestInteraction.nested(detail: TestDetail(name: "x")))
        XCTAssertEqual(read?.name, "nested")
        XCTAssertNil(read?.properties, "ingest would drop the whole event for it")
    }

    func testANumberThatIsntFiniteIsDroppedAndTheEventKept() {
        for amount in [Double.nan, .infinity, -.infinity] {
            let read = EventReader.read(TestInteraction.broken(amount: amount))
            XCTAssertEqual(read?.name, "broken")
            XCTAssertNil(read?.properties, "JSON can't hold \(amount)")
        }
    }

    func testAListWithANumberThatIsntFiniteIsDropped() throws {
        let values = try properties(EventReader.read(TestInteraction.measured(readings: [1.5, .nan], unit: "cm")))
        XCTAssertNil(values["readings"])
        XCTAssertEqual(values["unit"] as? String, "cm", "the rest is kept")
    }

    func testAStructIsntAnEvent() {
        XCTAssertNil(EventReader.read(TestState(savedRecipes: 1, plan: "yearly")))
    }

    func testAnEnumWithStringValuesUsesThem() {
        enum Plain: String, Encodable { case saved }
        XCTAssertEqual(EventReader.read(Plain.saved), EventReader.Event(name: "saved", properties: nil))
    }

    func testStateNamesBecomeSnakeCase() throws {
        let json = try XCTUnwrap(EventReader.readState(TestState(savedRecipes: 12, plan: "yearly")))
        let values = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(values["saved_recipes"] as? Int, 12)
        XCTAssertEqual(values["plan"] as? String, "yearly")
    }

    func testStateMustBeAnObject() {
        XCTAssertNil(EventReader.readState("not an object"))
    }
}
