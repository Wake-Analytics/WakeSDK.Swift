import Foundation

/// How long the app has actually been in front, for the life of the install.
///
/// Foreground time only, which is the whole reason this exists: it cannot be recovered
/// from event timestamps afterwards, because nothing in the event stream says when the
/// app stopped being looked at. Every event records the running total, so screen time
/// between any two events is one subtraction.
///
/// The moment counting began lives in memory only, and the total is saved on every read.
/// A crash or kill therefore loses the time since the last event, and the downtime before
/// the next launch never counts. Undercounting is the safe direction.
final class ScreenTime: @unchecked Sendable {

    private let store: KeyValueStore
    private let lock = NSLock()
    private var foregroundSince: Date?

    init(store: KeyValueStore) {
        self.store = store
    }

    /// The app came to the front: start counting.
    func resumed(now: Date) {
        lock.lock(); defer { lock.unlock() }
        // Already counting: a second resume without a background in between would
        // otherwise discard the segment in flight.
        guard foregroundSince == nil else { return }
        foregroundSince = now
    }

    /// The app went away: bank the segment that just ended.
    func backgrounded(now: Date) {
        lock.lock(); defer { lock.unlock() }
        guard foregroundSince != nil else { return }
        _ = bank(now: now)
        foregroundSince = nil
    }

    /// Foreground seconds so far, saved so a crash can't lose them.
    func total(now: Date) -> TimeInterval {
        lock.lock(); defer { lock.unlock() }
        return bank(now: now)
    }

    /// Erasure. The total is a fact about a person's use of the app, so it goes when the
    /// subject does.
    func reset() {
        lock.lock(); defer { lock.unlock() }
        foregroundSince = nil
        store.set(nil, forKey: Keys.screenTime)
    }

    // MARK: Helpers (lock held)

    private func bank(now: Date) -> TimeInterval {
        var state = load()
        guard let since = foregroundSince else { return state.total }
        state.total += max(0, now.timeIntervalSince(since))
        foregroundSince = now
        save(state)
        return state.total
    }

    private func load() -> PersistedScreenTime {
        guard let raw = store.string(forKey: Keys.screenTime),
              let data = raw.data(using: .utf8),
              let state = try? JSONDecoder().decode(PersistedScreenTime.self, from: data)
        else { return PersistedScreenTime() }
        return state
    }

    private func save(_ state: PersistedScreenTime) {
        guard let data = try? JSONEncoder().encode(state),
              let raw = String(data: data, encoding: .utf8) else { return }
        store.set(raw, forKey: Keys.screenTime)
    }
}

private struct PersistedScreenTime: Codable {
    var total: TimeInterval = 0
}
