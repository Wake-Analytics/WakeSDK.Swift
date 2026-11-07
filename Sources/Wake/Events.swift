/// An app's list of experiences, as string keys.
public protocol ExperienceKey: RawRepresentable, Sendable where RawValue == String {}

/// What every event type shares: it can be encoded, and it names the app's experiences so
/// `starts: .cooking` resolves.
///
/// `Sendable` also keeps these conformances off the main actor in a project that isolates
/// everything to it by default, where logging would otherwise be a build error in Swift 6.
public protocol WakeEvent: Encodable, Sendable {
    associatedtype Experience: ExperienceKey
}

/// The user did something.
public protocol InteractionEvent: WakeEvent {}

/// A view appeared or disappeared.
public protocol ViewEvent: WakeEvent {}

/// The app did something itself or reported a result.
public protocol SystemEvent: WakeEvent {}

extension Wake {
    public enum ViewPhase: Sendable {
        case appeared, disappeared

        var nameSuffix: String {
            switch self {
            case .appeared: return "Appeared"
            case .disappeared: return "Disappeared"
            }
        }
    }
}

public extension InteractionEvent {
    func log() {
        Wake.Core.shared.log(self, type: .interaction)
    }

    func log(starts experience: Experience) {
        Wake.Core.shared.log(self, type: .interaction, intent: .start(experience.rawValue))
    }

    func log(ends experience: Experience) {
        Wake.Core.shared.log(self, type: .interaction, intent: .end(experience.rawValue))
    }
}

public extension ViewEvent {
    func log(_ phase: Wake.ViewPhase) {
        Wake.Core.shared.log(self, type: .view, nameSuffix: phase.nameSuffix)
    }

    func log(_ phase: Wake.ViewPhase, starts experience: Experience) {
        Wake.Core.shared.log(self, type: .view, nameSuffix: phase.nameSuffix, intent: .start(experience.rawValue))
    }

    func log(_ phase: Wake.ViewPhase, ends experience: Experience) {
        Wake.Core.shared.log(self, type: .view, nameSuffix: phase.nameSuffix, intent: .end(experience.rawValue))
    }
}

public extension SystemEvent {
    func log() {
        Wake.Core.shared.log(self, type: .system)
    }

    func log(starts experience: Experience) {
        Wake.Core.shared.log(self, type: .system, intent: .start(experience.rawValue))
    }

    func log(ends experience: Experience) {
        Wake.Core.shared.log(self, type: .system, intent: .end(experience.rawValue))
    }
}
