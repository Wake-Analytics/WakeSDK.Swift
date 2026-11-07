import Foundation

extension Wake {
    /// A row's place in an experience. Everything is nil outside one.
    struct ExperienceStamp: Sendable, Equatable {
        var experience: String?
        var experienceID: String?
        var parentID: String?
        var mark: Mark?

        static let none = ExperienceStamp()
    }

    enum Mark: String, Codable, Sendable {
        case start, end
    }

    /// What a logging call asked for. A call takes one at most.
    enum ExperienceIntent: Sendable, Equatable {
        case start(String)
        case end(String)
    }
}

/// The experiences open right now, innermost last, and the stamp each event gets.
///
/// Held in memory only: when the app is killed, its open experiences simply stop, and
/// queries read the missing end as unfinished. Not thread-safe; `Core` holds its lock.
///
/// After the timeout an experience stops collecting events, but its end still counts if it
/// arrives before a new attempt starts. Someone who waits out a 70 minute timer and then taps
/// Finish really did finish.
struct ExperienceTracker {
    static let timeout: TimeInterval = 30 * 60

    private struct Open {
        let key: String
        let id: String
    }

    private var stack: [Open] = []
    private var lapsed: [Open] = []
    private var lastActivity: Date?

    /// `countsAsActivity` is false for system events, which can happen with nobody looking, so
    /// a sync that keeps failing can't hold a forgotten experience open. A system event that
    /// starts or ends an experience still counts, because it's part of that attempt.
    mutating func stamp(
        _ intent: Wake.ExperienceIntent?,
        now: Date,
        countsAsActivity: Bool = true,
        newID: () -> String
    ) -> Wake.ExperienceStamp {
        // Checked as each event arrives, so nothing runs on a timer.
        if let lastActivity, now.timeIntervalSince(lastActivity) > Self.timeout {
            lapsed += stack
            stack = []
        }
        if countsAsActivity || intent != nil {
            lastActivity = now
        }

        switch intent {
        case .start(let key) where !stack.contains { $0.key == key }:
            // A new attempt means the lapsed one is over.
            lapsed.removeAll { $0.key == key }
            let parent = stack.last?.id
            let open = Open(key: key, id: newID())
            stack.append(open)
            return .init(experience: key, experienceID: open.id, parentID: parent, mark: .start)

        case .end(let key):
            if let index = stack.lastIndex(where: { $0.key == key }) {
                let open = stack[index]
                // Anything still open inside it ends with it, unfinished.
                stack.removeSubrange(index...)
                return .init(experience: key, experienceID: open.id, mark: .end)
            }
            if let index = lapsed.lastIndex(where: { $0.key == key }) {
                let open = lapsed[index]
                lapsed.removeSubrange(index...)
                return .init(experience: key, experienceID: open.id, mark: .end)
            }
            return plain

        default:
            return plain
        }
    }

    private var plain: Wake.ExperienceStamp {
        guard let open = stack.last else { return .none }
        return .init(experience: open.key, experienceID: open.id)
    }
}
