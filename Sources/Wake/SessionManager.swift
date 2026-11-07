import Foundation

/// Tracks the current session, whose id every event carries. A session ends when the app
/// comes back after longer than the timeout. Its length is the difference in screen time
/// between its first and last events.
final class SessionManager: @unchecked Sendable {
    private let store: KeyValueStore
    private let uuid: () -> String
    private let timeout: TimeInterval
    private let lock = NSLock()

    init(store: KeyValueStore, uuid: @escaping () -> String, timeout: TimeInterval = 600) {
        self.store = store
        self.uuid = uuid
        self.timeout = timeout
    }

    var currentSessionID: String? {
        lock.lock(); defer { lock.unlock() }
        return load()?.id
    }

    /// Resumes the session when the gap since it was last on screen is within the timeout,
    /// otherwise begins a new one.
    func activated(now: Date) {
        lock.lock(); defer { lock.unlock() }

        guard var session = load(),
              now.timeIntervalSince(session.lastBackgroundTS ?? session.lastForegroundTS ?? session.startTS) <= timeout
        else {
            save(PersistedSession(id: uuid(), startTS: now, lastForegroundTS: now, lastBackgroundTS: nil))
            return
        }
        session.lastForegroundTS = now
        session.lastBackgroundTS = nil
        save(session)
    }

    /// The session stays open until a later `activated` finds it timed out.
    func backgrounded(now: Date) {
        lock.lock(); defer { lock.unlock() }
        guard var session = load() else { return }
        session.lastForegroundTS = nil
        session.lastBackgroundTS = now
        save(session)
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        store.set(nil, forKey: Keys.session)
    }

    // MARK: Helpers (lock held)

    private func load() -> PersistedSession? {
        guard let raw = store.string(forKey: Keys.session),
              let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(PersistedSession.self, from: data)
    }

    private func save(_ session: PersistedSession) {
        guard let data = try? JSONEncoder().encode(session),
              let raw = String(data: data, encoding: .utf8) else { return }
        store.set(raw, forKey: Keys.session)
    }
}

private struct PersistedSession: Codable {
    var id: String
    var startTS: Date
    var lastForegroundTS: Date?
    var lastBackgroundTS: Date?
}
