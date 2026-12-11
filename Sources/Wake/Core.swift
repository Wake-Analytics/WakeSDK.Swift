import Foundation

extension Wake {

    /// The runtime logging core: identity, consent state, and the record path.
    final class Core: @unchecked Sendable {

        static let shared: Core = {
            let store = UserDefaultsStore()
            let clock = SystemClock()
            let buffer = FileEventBuffer.makeDefault()
            let uploader = Uploader(buffer: buffer, http: URLSessionHTTPClient(), store: store)
            let transport = Transport(buffer: buffer, uploader: uploader)
            let sessions = SessionManager(store: store, uuid: { TimeOrderedID.make() })
            return Core(
                store: store, clock: clock, sink: transport, lifecycle: transport,
                sessions: sessions, screenTime: ScreenTime(store: store),
                appLifecycle: SystemLifecycleObserver(),
                appOrigin: SystemAppOrigin(),
                installUUID: { UUID().uuidString }
            )
        }()

        private let lock = NSLock()
        private let store: KeyValueStore
        private let clock: Clock
        private let sink: EventSink
        private let lifecycle: TransportLifecycle?
        private let sessions: SessionManager?
        private let screenTime: ScreenTime?
        private let appLifecycle: (any AppLifecycleObserver)?
        private let appOrigin: (any AppOriginSource)?
        /// IDs of events and experiences, which begin with the time they were made.
        private let uuid: () -> String
        /// The install's ID, which is random throughout, so it says nothing about when
        /// the app was installed.
        private let installUUID: () -> String

        private enum State {
            case inactive
            case active(Active)
        }

        private struct Active {
            let apiKey: String
            let installID: String
            let dictionaryRevision: Int?
        }

        private var state: State = .inactive
        private var experiences = ExperienceTracker()
        private var onScreen = false
        private var stateProvider: (@MainActor () -> String?)?
        private var stateSnapshot: String?

        init(
            store: KeyValueStore = UserDefaultsStore(),
            clock: Clock = SystemClock(),
            sink: EventSink = NoopSink(),
            lifecycle: TransportLifecycle? = nil,
            sessions: SessionManager? = nil,
            screenTime: ScreenTime? = nil,
            appLifecycle: (any AppLifecycleObserver)? = nil,
            appOrigin: (any AppOriginSource)? = nil,
            uuid: @escaping () -> String = { TimeOrderedID.make() },
            installUUID: (() -> String)? = nil
        ) {
            self.store = store
            self.clock = clock
            self.sink = sink
            self.lifecycle = lifecycle
            self.sessions = sessions
            self.screenTime = screenTime
            self.appLifecycle = appLifecycle
            self.appOrigin = appOrigin
            self.uuid = uuid
            self.installUUID = installUUID ?? uuid
        }

        // MARK: Lifecycle

        /// Activates collection. Idempotent: re-starting keeps the install id.
        /// Said in debug and TestFlight builds when `start` has no dictionary revision.
        static let noRevisionMessage = "Wake.start has no dictionaryRevision, so Wake can't tell what this build's release changed. Set it to the revision save_dictionaries returned."

        func start(apiKey: String, dictionaryRevision: Int? = nil, isTestBuild: Bool = Environment.isSandbox) {
            if isTestBuild, (dictionaryRevision ?? 0) <= 0 {
                Diag.error(Self.noRevisionMessage)
            }
            let (installID, isNewInstall): (String, Bool) = {
                lock.lock()
                defer { lock.unlock() }
                let (id, isNew) = ensureInstallID()
                state = .active(Active(apiKey: apiKey, installID: id, dictionaryRevision: dictionaryRevision.flatMap { $0 > 0 ? $0 : nil }))
                return (id, isNew)
            }()

            Diag.debug("started · install_id \(installID)")
            // Read on the main thread, which is where an app starts Wake, before any event needs it.
            _ = Environment.screenWidth
            lifecycle?.start(apiKey: apiKey, installID: installID)

            sessions?.activated(now: clock.now())
            startAppLifecycle()
            if isNewInstall {
                recordFirstLaunch()
            }
        }

        private func recordFirstLaunch() {
            guard let appOrigin else {
                record(type: .system, name: AutoEvent.firstLaunch)
                return
            }
            Task { [weak self] in
                let date = await appOrigin.originalDownloadDate()
                self?.record(type: .system, name: AutoEvent.firstLaunch, properties: Self.originProperties(date))
            }
        }

        private static func originProperties(_ date: Date?) -> String? {
            guard let date else { return nil }
            let values = [AutoEvent.originalDownloadTS: ISO8601DateFormatter().string(from: date)]
            guard let data = try? JSONSerialization.data(withJSONObject: values) else { return nil }
            return String(data: data, encoding: .utf8)
        }

        /// Stops collection, erases the local subject, and queues the server
        /// erasure beacon.
        func deleteData() {
            let erasedID: String? = {
                lock.lock()
                defer { lock.unlock() }
                let id = store.string(forKey: Keys.installID)
                if let id { store.set(id, forKey: Keys.pendingErasureID) }
                store.set(nil, forKey: Keys.installID)
                store.setInteger(nil, forKey: Keys.sequence)
                store.set(nil, forKey: Keys.loggedTransactions)
                state = .inactive
                experiences = ExperienceTracker()
                onScreen = false
                stateSnapshot = nil
                return id
            }()
            sessions?.reset()
            screenTime?.reset()
            if let erasedID { lifecycle?.requestErasure(installID: erasedID) }
        }

#if DEBUG || WAKE_IDENTITY_TOOLS
        // MARK: Identity control (manual testing seam)

        var debugCurrentInstallID: String? {
            lock.lock(); defer { lock.unlock() }
            return store.string(forKey: Keys.installID)
        }

        func debugResetIdentity() {
            lock.lock()
            store.set(nil, forKey: Keys.installID)
            store.setInteger(nil, forKey: Keys.sequence)
            state = .inactive
            experiences = ExperienceTracker()
            onScreen = false
            lock.unlock()
            sessions?.reset()
        }

        func debugSetInstallID(_ id: String) {
            lock.lock()
            store.set(id, forKey: Keys.installID)
            store.setInteger(nil, forKey: Keys.sequence)
            state = .inactive
            experiences = ExperienceTracker()
            onScreen = false
            lock.unlock()
            sessions?.reset()
        }
#endif // DEBUG || WAKE_IDENTITY_TOOLS

        // MARK: App lifecycle → screen time, sessions and the final upload

        private func startAppLifecycle() {
            guard let appLifecycle else {
                screenTime?.resumed(now: clock.now())
                return
            }
            appLifecycle.onForeground = { [weak self] in self?.handleForeground() }
            appLifecycle.onBackground = { [weak self] in self?.handleBackground() }
            appLifecycle.start()
            // A launch in the background isn't screen time, and isn't someone opening the app.
            appLifecycle.whenInForeground { [weak self] in self?.handleForeground() }
        }

        private func handleForeground() {
            guard isActive else { return }
            let now = clock.now()
            screenTime?.resumed(now: now)
            sessions?.activated(now: now)
            // The system also reports the app active again after a permission alert or Control
            // Center, which isn't someone coming back.
            if setOnScreen(true) {
                record(type: .interaction, name: AutoEvent.appForegrounded)
            }
        }

        private func handleBackground() {
            guard isActive else { return }
            // Logged first, so it records the running total up to this moment. Only if the app
            // was on screen, which is what makes it safe to count as activity.
            if setOnScreen(false) {
                record(type: .interaction, name: AutoEvent.appBackgrounded)
            }
            let now = clock.now()
            screenTime?.backgrounded(now: now)
            sessions?.backgrounded(now: now)
            lifecycle?.flush()
        }

        /// Whether this changed anything.
        private func setOnScreen(_ value: Bool) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard onScreen != value else { return false }
            onScreen = value
            return true
        }

        // MARK: State

        func setStateProvider(_ provider: @escaping @MainActor () -> String?) {
            lock.lock()
            stateProvider = provider
            lock.unlock()
            if Thread.isMainThread { _ = currentState() }
        }

        /// State a wrapping package gives as a snapshot, which every event takes until the next,
        /// from whichever thread it's logged on.
        func setStateSnapshot(_ state: String?) {
            lock.lock()
            stateProvider = { state }
            stateSnapshot = state
            lock.unlock()
        }

        /// The app's state right now on the main thread, and the latest snapshot on any
        /// other, where waiting for the main thread could deadlock.
        private func currentState() -> String? {
            lock.lock()
            let provider = stateProvider
            let snapshot = stateSnapshot
            lock.unlock()
            guard let provider else { return nil }

            guard Thread.isMainThread else {
                DispatchQueue.main.async { [weak self] in _ = self?.currentState() }
                return snapshot
            }
            // Outside the lock, because this runs the app's own code.
            let fresh = MainActor.assumeIsolated { provider() }
            lock.lock()
            stateSnapshot = fresh
            lock.unlock()
            return fresh
        }

        // MARK: Logging

        /// Whether `start` has been called: nothing is written before it.
        private var isActive: Bool {
            lock.lock(); defer { lock.unlock() }
            if case .active = state { return true }
            return false
        }

        func log<Event: WakeEvent>(
            _ event: Event,
            type: EventType,
            nameSuffix: String = "",
            intent: ExperienceIntent? = nil
        ) {
            guard isActive else {
                Diag.debug("`\(event)` not recorded — Wake.start(apiKey:) hasn't been called")
                return
            }
            guard let read = EventReader.read(event) else { return }
            record(type: type, name: read.name + nameSuffix, properties: read.properties, intent: intent)
        }

        /// Logs an event a wrapping package names, with its labeled values.
        func log(named name: String, values: [String: Any], type: EventType, intent: ExperienceIntent?) {
            guard isActive else {
                Diag.debug("`\(name)` not recorded — Wake.start(apiKey:) hasn't been called")
                return
            }
            guard let read = EventReader.read(name: name, values: values) else { return }
            record(type: type, name: read.name, properties: read.properties, intent: intent)
        }

        /// Logs `$purchase`, once per transaction on this install.
        func logPurchase(_ facts: PurchaseFacts?, intent: ExperienceIntent?) {
            guard let facts else { return }
            guard isActive else {
                Diag.debug("purchase not recorded — Wake.start(apiKey:) hasn't been called")
                return
            }
            let isNew: Bool = {
                lock.lock(); defer { lock.unlock() }
                return LoggedTransactions(store: store).insert(facts.transactionID)
            }()
            guard isNew else {
                Diag.debug("transaction \(facts.transactionID) was already logged")
                return
            }
            record(
                type: .system, name: AutoEvent.purchase, properties: facts.properties, intent: intent,
                eventID: facts.eventID, isSandbox: facts.isSandbox
            )
        }

        /// Records one event. Its experience and sequence are fixed here, in logging order.
        func record(
            type: EventType,
            name: String,
            properties: String? = nil,
            intent: ExperienceIntent? = nil,
            eventID: String? = nil,
            isSandbox: Bool = Environment.isSandbox
        ) {
            let now = clock.now()
            let ordered: (id: String, sequence: Int, stamp: ExperienceStamp, dictionaryRevision: Int?)? = {
                lock.lock()
                defer { lock.unlock() }
                guard case .active(let active) = state else { return nil }
                let stamp = experiences.stamp(intent, now: now, countsAsActivity: type != .system, newID: uuid)
                return (eventID ?? uuid(), nextSequence(), stamp, active.dictionaryRevision)
            }()
            guard let ordered else {
                Diag.debug("`\(name)` not recorded — Wake.start(apiKey:) hasn't been called")
                return
            }

            sink.receive(Envelope(
                eventID: ordered.id,
                type: type,
                name: name,
                properties: properties,
                time: now,
                screenTime: screenTime?.total(now: now) ?? 0,
                eventSequence: ordered.sequence,
                sdkVersion: Wake.sdkVersion,
                stamp: ordered.stamp,
                state: Self.carriesState(name: name, stamp: ordered.stamp) ? currentState() : nil,
                sessionID: sessions?.currentSessionID,
                isSandbox: isSandbox,
                osVersion: Environment.osVersion,
                appVersion: Environment.appVersion,
                dictionaryRevision: ordered.dictionaryRevision,
                platform: Environment.platform,
                device: Environment.device,
                deviceType: Environment.deviceType,
                screenWidth: Environment.screenWidth,
                locale: Environment.locale,
                country: Environment.country
            ))
        }

        /// The app's state goes on the rows that start or end an experience, and on each
        /// time the app comes to the screen, so a visit with no experience in it has one too.
        private static func carriesState(name: String, stamp: ExperienceStamp) -> Bool {
            stamp.mark != nil || name == AutoEvent.appForegrounded
        }

        // MARK: Helpers (lock held)

        private func ensureInstallID() -> (id: String, isNew: Bool) {
            if let existing = store.string(forKey: Keys.installID) {
                return (existing, false)
            }
            let fresh = installUUID()
            store.set(fresh, forKey: Keys.installID)
            return (fresh, true)
        }

        private func nextSequence() -> Int {
            let next = (store.integer(forKey: Keys.sequence) ?? 0) + 1
            store.setInteger(next, forKey: Keys.sequence)
            return next
        }
    }
}
