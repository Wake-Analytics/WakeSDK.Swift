import XCTest
@testable import Wake

final class LoggingCoreTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func makeCore(
        sink: EventSink,
        store: InMemoryStore = InMemoryStore(),
        clock: Clock? = nil
    ) -> Wake.Core {
        let clock = clock ?? ManualClock(date: t0)
        return Wake.Core(
            store: store, clock: clock, sink: sink,
            sessions: SessionManager(store: store, uuid: { "session-1" }),
            screenTime: ScreenTime(store: store),
            uuid: CountingUUID().next
        )
    }

    // The fundamentals' "Following one question" table, exactly.
    func testOneAttemptLogsTheFundamentalsTable() {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k")

        core.log(TestView.recipeDetail, type: .view, nameSuffix: Wake.ViewPhase.appeared.nameSuffix, intent: .start(TestExperience.cooking.rawValue))
        core.log(TestView.tips, type: .view, nameSuffix: Wake.ViewPhase.appeared.nameSuffix, intent: .start(TestExperience.tips.rawValue))
        core.log(TestInteraction.finishTipsTapped, type: .interaction, intent: .end(TestExperience.tips.rawValue))
        core.log(TestInteraction.startTimerTapped, type: .interaction)
        core.log(TestInteraction.finishCookingTapped, type: .interaction, intent: .end(TestExperience.cooking.rawValue))

        let rows = sink.received.filter { !$0.name.hasPrefix("$") }
        XCTAssertEqual(rows.map(\.name), [
            "recipeDetailAppeared", "tipsAppeared", "finishTipsTapped", "startTimerTapped", "finishCookingTapped",
        ])
        XCTAssertEqual(rows.map(\.type), [.view, .view, .interaction, .interaction, .interaction])
        XCTAssertEqual(rows.map(\.stamp.experience), ["cooking", "tips", "tips", "cooking", "cooking"])
        XCTAssertEqual(rows.map(\.stamp.mark), [.start, .start, .end, nil, .end])

        let cooking = rows[0].stamp.experienceID
        let tips = rows[1].stamp.experienceID
        XCTAssertNotNil(cooking)
        XCTAssertNotNil(tips)
        XCTAssertNotEqual(cooking, tips)
        XCTAssertEqual(rows.map(\.stamp.experienceID), [cooking, tips, tips, cooking, cooking])
        XCTAssertEqual(rows.map(\.stamp.parentID), [nil, cooking, nil, nil, nil])
    }

    func testAViewsNameSaysWhichPhase() {
        XCTAssertEqual(Wake.ViewPhase.appeared.nameSuffix, "Appeared")
        XCTAssertEqual(Wake.ViewPhase.disappeared.nameSuffix, "Disappeared")
    }

    func testPropertiesReachTheEnvelope() throws {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k")

        core.log(TestInteraction.unitsPicked(units: "metric"), type: .interaction)

        XCTAssertEqual(sink.received.last?.properties, #"{"units":"metric"}"#)
    }

    func testAValueThatCantBeStoredIsDroppedAndTheEventKept() {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k")

        core.log(TestInteraction.broken(amount: .nan), type: .interaction)

        XCTAssertEqual(sink.received.last?.name, "broken")
        XCTAssertNil(sink.received.last?.properties)
    }

    func testEnvelopeFieldsAreStamped() {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k")

        core.record(type: .system, name: "saveSucceeded")

        let e = sink.received.last
        XCTAssertEqual(e?.time, t0)
        XCTAssertEqual(e?.sdkVersion, Wake.sdkVersion)
        XCTAssertEqual(e?.sessionID, "session-1")
        XCTAssertNotNil(e?.osVersion)
    }

    // MARK: State

    @MainActor
    func testEveryEventCarriesTheDictionaryRevisionStartWasGiven() {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k", dictionaryRevision: 7)
        core.log(TestInteraction.startTimerTapped, type: .interaction)
        XCTAssertFalse(sink.received.isEmpty)
        XCTAssertTrue(sink.received.allSatisfy { $0.dictionaryRevision == 7 })
    }

    func testWithoutARevisionEventsCarryNone() {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k", dictionaryRevision: 0)
        core.log(TestInteraction.startTimerTapped, type: .interaction)
        XCTAssertTrue(sink.received.allSatisfy { $0.dictionaryRevision == nil }, "0 isn't a revision")
    }

    func testStateIsOnlyOnStartAndEndRows() {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k")
        core.setStateProvider { EventReader.readState(TestState(savedRecipes: 12, plan: "yearly")) }

        core.log(TestInteraction.startTimerTapped, type: .interaction, intent: .start("cooking"))
        core.log(TestInteraction.startTimerTapped, type: .interaction)
        core.log(TestInteraction.finishCookingTapped, type: .interaction, intent: .end("cooking"))

        let rows = sink.received.suffix(3).map(\.state)
        let state = #"{"plan":"yearly","saved_recipes":12}"#
        XCTAssertEqual(rows, [state, nil, state])
    }

    @MainActor
    func testStateIsReadAsEachRowIsLogged() {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k")
        var saved = 1
        core.setStateProvider { EventReader.readState(TestState(savedRecipes: saved, plan: "yearly")) }

        core.log(TestInteraction.startTimerTapped, type: .interaction, intent: .start("cooking"))
        saved = 2
        core.log(TestInteraction.finishCookingTapped, type: .interaction, intent: .end("cooking"))

        XCTAssertEqual(sink.received.suffix(2).map(\.state), [
            #"{"plan":"yearly","saved_recipes":1}"#,
            #"{"plan":"yearly","saved_recipes":2}"#,
        ])
    }

    @MainActor
    func testARepeatStartCarriesNoState() {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k")
        core.setStateProvider { EventReader.readState(TestState(savedRecipes: 1, plan: "yearly")) }

        core.log(TestInteraction.startTimerTapped, type: .interaction, intent: .start("cooking"))
        core.log(TestInteraction.startTimerTapped, type: .interaction, intent: .start("cooking"))

        XCTAssertNil(sink.received.last?.stamp.mark)
        XCTAssertNil(sink.received.last?.state)
    }

    @MainActor
    func testAnEventFromAnotherThreadGetsTheLatestSnapshot() async {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k")
        core.setStateProvider { EventReader.readState(TestState(savedRecipes: 7, plan: "yearly")) }

        await Task.detached {
            core.log(TestInteraction.startTimerTapped, type: .interaction, intent: .start("cooking"))
        }.value

        XCTAssertEqual(sink.received.last?.state, #"{"plan":"yearly","saved_recipes":7}"#)
    }

    func testWithoutAProviderThereIsNoState() {
        let sink = CollectingSink()
        let core = makeCore(sink: sink)
        core.start(apiKey: "k")

        core.log(TestInteraction.startTimerTapped, type: .interaction, intent: .start("cooking"))

        XCTAssertNil(sink.received.last?.state)
    }

    // MARK: Screen time

    func testEveryEventCarriesTheRunningTotal() {
        let clock = MutableClock(t0)
        let sink = CollectingSink()
        let core = makeCore(sink: sink, clock: clock)
        core.start(apiKey: "k")

        clock.date = t0.addingTimeInterval(30)
        core.record(type: .system, name: "saveSucceeded")
        clock.date = t0.addingTimeInterval(90)
        core.record(type: .system, name: "saveSucceeded")

        XCTAssertEqual(sink.received.suffix(2).map(\.screenTime), [30, 90])
    }
}
