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
struct ExperienceTracker {
    static let timeout: TimeInterval = 30 * 60

    private struct Open {
        let key: String
        let id: String
    }

    private var stack: [Open] = []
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
            stack = []
        }
        if countsAsActivity || intent != nil {
            lastActivity = now
        }

        switch intent {
        case .start(let key) where !stack.contains { $0.key == key }:
            let parent = stack.last?.id
            let open = Open(key: key, id: newID())
            stack.append(open)
            return .init(experience: key, experienceID: open.id, parentID: parent, mark: .start)

        case .end(let key):
            guard let index = stack.lastIndex(where: { $0.key == key }) else { return plain }
            let open = stack[index]
            // Anything still open inside it ends with it, unfinished.
            stack.removeSubrange(index...)
            return .init(experience: key, experienceID: open.id, mark: .end)

        default:
            return plain
        }
    }

    private var plain: Wake.ExperienceStamp {
        guard let open = stack.last else { return .none }
        return .init(experience: open.key, experienceID: open.id)
    }
}
