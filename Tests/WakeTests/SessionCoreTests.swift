import XCTest
@testable import Wake

/// Integration: Core wiring sessions, screen time and the app lifecycle into the record path.
final class SessionCoreTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1000)

    private func makeCore(
        clock: Clock,
        store: InMemoryStore,
        sink: EventSink,
        appLifecycle: (any AppLifecycleObserver)? = nil,
        lifecycle: TransportLifecycle? = nil
    ) -> Wake.Core {
        Wake.Core(
            store: store, clock: clock, sink: sink, lifecycle: lifecycle,
            sessions: SessionManager(store: store, uuid: { UUID().uuidString }),
            screenTime: ScreenTime(store: store),
            appLifecycle: appLifecycle, uuid: CountingUUID().next
        )
    }

    func testStartLogsOnlyFirstLaunch() {
        let sink = CollectingSink()
        let core = makeCore(clock: ManualClock(date: t0), store: InMemoryStore(), sink: sink)

        core.start(apiKey: "k")

        XCTAssertEqual(sink.received.map(\.name), ["$firstLaunch"])
        XCTAssertEqual(sink.received.first?.type, .system)
        XCTAssertNotNil(sink.received.first?.sessionID)
    }

    func testFirstLaunchOnlyOncePerInstall() {
        let store = InMemoryStore()
        makeCore(clock: ManualClock(date: t0), store: store, sink: CollectingSink())
            .start(apiKey: "k")

        let sink2 = CollectingSink()
        makeCore(clock: ManualClock(date: t0.addingTimeInterval(10_000)), store: store, sink: sink2)
            .start(apiKey: "k")

        XCTAssertTrue(sink2.received.isEmpty, "not a fresh install, and sessions log nothing")
    }

    func testEventsAreStampedWithCurrentSession() {
        let sink = CollectingSink()
        let core = makeCore(clock: ManualClock(date: t0), store: InMemoryStore(), sink: sink)
        core.start(apiKey: "k")
        let sid = sink.received.first?.sessionID

        core.record(type: .system, name: "saveSucceeded")

        XCTAssertEqual(sink.received.last?.sessionID, sid)
    }

    func testForegroundAfterTimeoutStartsNewSession() {
        let clock = MutableClock(t0)
        let observer = ManualLifecycleObserver()
        let sink = CollectingSink()
        let core = makeCore(clock: clock, store: InMemoryStore(), sink: sink, appLifecycle: observer)
        core.start(apiKey: "k")
        let first = sink.received.first?.sessionID

        observer.fireBackground()
        clock.date = t0.addingTimeInterval(2000)
        observer.fireForeground()
        core.record(type: .system, name: "saveSucceeded")

        XCTAssertNotEqual(sink.received.last?.sessionID, first)
    }

    // MARK: $appForegrounded

    func testALaunchOnScreenLogsItOnce() {
        let observer = ManualLifecycleObserver()
        let sink = CollectingSink()
        let core = makeCore(clock: ManualClock(date: t0), store: InMemoryStore(), sink: sink, appLifecycle: observer)

        core.start(apiKey: "k")
        observer.fireForeground() // The system reports the app active right after launch.
        core.start(apiKey: "k")

        let rows = sink.received.filter { $0.name == "$appForegrounded" }
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.type, .interaction)
        XCTAssertNotNil(rows.first?.sessionID)
    }

    @MainActor
    func testComingToTheScreenCarriesTheAppsState() {
        let observer = ManualLifecycleObserver()
        let sink = CollectingSink()
        let core = makeCore(clock: ManualClock(date: t0), store: InMemoryStore(), sink: sink, appLifecycle: observer)
        var saved = 3
        core.setStateProvider { #"{"saved_recipes":\#(saved)}"# }

        core.start(apiKey: "k")
        observer.fireBackground()
        saved = 4
        observer.fireForeground()

        let rows = sink.received.filter { $0.name == "$appForegrounded" }
        XCTAssertEqual(rows.map(\.state), [#"{"saved_recipes":3}"#, #"{"saved_recipes":4}"#], "read afresh on each visit")
        XCTAssertNil(sink.received.first { $0.name == "$appBackgrounded" }?.state, "leaving carries none")
    }

    func testBecomingActiveWithoutLeavingLogsNothing() {
        let observer = ManualLifecycleObserver()
        let sink = CollectingSink()
        let core = makeCore(clock: ManualClock(date: t0), store: InMemoryStore(), sink: sink, appLifecycle: observer)
        core.start(apiKey: "k")
        let before = sink.received.count

        observer.fireForeground() // After a permission alert or Control Center.

        XCTAssertEqual(sink.received.count, before)
    }

    func testAReturnFromTheBackgroundLogsIt() {
        let observer = ManualLifecycleObserver()
        let sink = CollectingSink()
        let core = makeCore(clock: ManualClock(date: t0), store: InMemoryStore(), sink: sink, appLifecycle: observer)
        core.start(apiKey: "k")

        observer.fireBackground()
        observer.fireForeground()

        XCTAssertEqual(sink.received.filter { $0.name == "$appForegrounded" }.count, 2)
        XCTAssertEqual(sink.received.last?.name, "$appForegrounded")
    }

    // Back an hour later to the screen they left, scroll for 20 minutes, leave. No view appears.
    func testAReturnVisitHasItsOwnSessionAndLength() {
        let clock = MutableClock(t0)
        let observer = ManualLifecycleObserver()
        let sink = CollectingSink()
        let core = makeCore(clock: clock, store: InMemoryStore(), sink: sink, appLifecycle: observer)
        core.start(apiKey: "k")
        observer.fireBackground()
        let firstSession = sink.received.last?.sessionID

        clock.date = t0.addingTimeInterval(3600)
        observer.fireForeground()
        clock.date = t0.addingTimeInterval(3600 + 1200)
        observer.fireBackground()

        let rows = sink.received.suffix(2)
        XCTAssertEqual(rows.map(\.name), ["$appForegrounded", "$appBackgrounded"])
        XCTAssertEqual(rows.map(\.type), [.interaction, .interaction], "so they count as active")
        XCTAssertEqual(rows.first?.sessionID, rows.last?.sessionID)
        XCTAssertNotEqual(rows.first?.sessionID, firstSession)
        XCTAssertEqual((rows.last?.screenTime ?? 0) - (rows.first?.screenTime ?? 0), 1200)
    }

    func testALaunchInTheBackgroundLogsNeitherUntilItsOnScreen() {
        let observer = ManualLifecycleObserver()
        observer.launchedInBackground = true
        let sink = CollectingSink()
        let core = makeCore(clock: ManualClock(date: t0), store: InMemoryStore(), sink: sink, appLifecycle: observer)
        core.start(apiKey: "k")

        observer.fireBackground()
        XCTAssertFalse(sink.received.contains { $0.name.hasPrefix("$app") }, "nobody was looking")

        observer.fireForeground()
        XCTAssertEqual(sink.received.last?.name, "$appForegrounded")
    }

    func testComingBackKeepsAnExperienceOpen() {
        let clock = MutableClock(t0)
        let observer = ManualLifecycleObserver()
        let sink = CollectingSink()
        let core = makeCore(clock: clock, store: InMemoryStore(), sink: sink, appLifecycle: observer)
        core.start(apiKey: "k")
        core.log(TestInteraction.startTimerTapped, type: .interaction, intent: .start("cooking"))
        let id = sink.received.last?.stamp.experienceID
        observer.fireBackground()

        clock.date = t0.addingTimeInterval(60)
        observer.fireForeground()

        XCTAssertEqual(sink.received.last?.stamp.experienceID, id)
    }

    // MARK: $appBackgrounded

    func testBackgroundingLogsTheEventThenFlushes() {
        let spy = SpyLifecycle()
        let observer = ManualLifecycleObserver()
        let sink = CollectingSink()
        let core = makeCore(clock: ManualClock(date: t0), store: InMemoryStore(), sink: sink,
                            appLifecycle: observer, lifecycle: spy)
        core.start(apiKey: "k")

        observer.fireBackground()

        XCTAssertEqual(sink.received.last?.name, "$appBackgrounded")
        XCTAssertEqual(sink.received.last?.type, .interaction)
        XCTAssertEqual(spy.flushes, 1)
    }

    // Open the app, scroll for 20 minutes with nothing logged, close it.
    func testASessionsLengthIsOneSubtraction() {
        let clock = MutableClock(t0)
        let observer = ManualLifecycleObserver()
        let sink = CollectingSink()
        let core = makeCore(clock: clock, store: InMemoryStore(), sink: sink, appLifecycle: observer)
        core.start(apiKey: "k")

        core.log(TestView.recipeDetail, type: .view, nameSuffix: "Appeared")
        clock.date = t0.addingTimeInterval(1200)
        observer.fireBackground()

        let rows = sink.received.suffix(2)
        XCTAssertEqual(rows.map(\.name), ["recipeDetailAppeared", "$appBackgrounded"])
        XCTAssertEqual(rows.first?.sessionID, rows.last?.sessionID)
        XCTAssertEqual((rows.last?.screenTime ?? 0) - (rows.first?.screenTime ?? 0), 1200)
    }

    func testTimeInTheBackgroundDoesntCount() {
        let clock = MutableClock(t0)
        let observer = ManualLifecycleObserver()
        let sink = CollectingSink()
        let core = makeCore(clock: clock, store: InMemoryStore(), sink: sink, appLifecycle: observer)
        core.start(apiKey: "k")

        clock.date = t0.addingTimeInterval(60)
        observer.fireBackground()
        clock.date = t0.addingTimeInterval(3660)
        observer.fireForeground()
        clock.date = t0.addingTimeInterval(3670)
        core.record(type: .system, name: "saveSucceeded")

        XCTAssertEqual(sink.received.last?.screenTime, 70)
    }

    func testALaunchInTheBackgroundIsntScreenTime() {
        let clock = MutableClock(t0)
        let observer = ManualLifecycleObserver()
        observer.launchedInBackground = true
        let sink = CollectingSink()
        let core = makeCore(clock: clock, store: InMemoryStore(), sink: sink, appLifecycle: observer)
        core.start(apiKey: "k")

        clock.date = t0.addingTimeInterval(3600)
        core.record(type: .system, name: "syncFailed")
        XCTAssertEqual(sink.received.last?.screenTime, 0)

        observer.fireForeground()
        clock.date = t0.addingTimeInterval(3610)
        core.record(type: .system, name: "syncFailed")
        XCTAssertEqual(sink.received.last?.screenTime, 10, "counts once it's on screen")
    }

    func testAnOpenExperienceSurvivesAShortTripToTheBackground() {
        let clock = MutableClock(t0)
        let observer = ManualLifecycleObserver()
        let sink = CollectingSink()
        let core = makeCore(clock: clock, store: InMemoryStore(), sink: sink, appLifecycle: observer)
        core.start(apiKey: "k")

        core.log(TestInteraction.startTimerTapped, type: .interaction, intent: .start("cooking"))
        let id = sink.received.last?.stamp.experienceID
        observer.fireBackground()
        XCTAssertEqual(sink.received.last?.stamp.experienceID, id, "it happened during the attempt")

        clock.date = t0.addingTimeInterval(60)
        observer.fireForeground()
        core.log(TestInteraction.finishCookingTapped, type: .interaction, intent: .end("cooking"))
        XCTAssertEqual(sink.received.last?.stamp.experienceID, id)
        XCTAssertEqual(sink.received.last?.stamp.mark, .end)
    }

    func testABackgroundSyncDoesntKeepAForgottenExperienceOpen() {
        let clock = MutableClock(t0)
        let sink = CollectingSink()
        let core = makeCore(clock: clock, store: InMemoryStore(), sink: sink)
        core.start(apiKey: "k")
        core.log(TestInteraction.startTimerTapped, type: .interaction, intent: .start("cooking"))

        for minute in stride(from: 10.0, through: 40.0, by: 10.0) {
            clock.date = t0.addingTimeInterval(minute * 60)
            core.log(TestSystem.saveSucceeded, type: .system)
        }

        XCTAssertNil(sink.received.last?.stamp.experienceID, "closed 30 minutes after the last real activity")
    }

    // MARK: After erasure

    func testAfterDeleteDataLifecycleWritesNothing() {
        let store = InMemoryStore()
        let observer = ManualLifecycleObserver()
        let sink = CollectingSink()
        let core = makeCore(clock: ManualClock(date: t0), store: store, sink: sink, appLifecycle: observer)
        core.start(apiKey: "k")
        core.deleteData()
        store.set(nil, forKey: Keys.pendingErasureID)
        let before = sink.received.count

        observer.fireBackground()
        observer.fireForeground()

        XCTAssertTrue(store.isEmpty, "nothing is written until there is consent again")
        XCTAssertEqual(sink.received.count, before)
    }
}
