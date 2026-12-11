import Foundation

extension Wake {

    enum EventType: String, Codable, Sendable {
        case interaction, view, system
    }

    /// An event as it leaves the logging core, headed for a sink.
    struct Envelope: Sendable, Equatable {
        /// Idempotency key; ingest merges copies on it.
        let eventID: String
        let type: EventType
        let name: String
        /// A JSON object, or nil when there are none.
        let properties: String?
        let time: Date
        /// Running foreground seconds for this install.
        let screenTime: TimeInterval
        /// Monotonic per device; the ordering authority.
        let eventSequence: Int
        let sdkVersion: String

        /// Set as the event is logged and stored with it, so a retried upload carries the
        /// same values and its copies merge.
        var stamp: ExperienceStamp
        /// A JSON object, set only on rows that start or end an experience, and on
        /// `$appForegrounded`.
        var state: String?

        var sessionID: String?
        var isSandbox: Bool
        var osVersion: String?
        var appVersion: String?
        /// The revision of the app's dictionary the build was written with.
        var dictionaryRevision: Int?
        var platform: String?
        var device: String?
        var deviceType: String?
        var screenWidth: Int?
        var locale: String?
        var country: String?

        init(
            eventID: String,
            type: EventType,
            name: String,
            properties: String? = nil,
            time: Date,
            screenTime: TimeInterval,
            eventSequence: Int,
            sdkVersion: String,
            stamp: ExperienceStamp = .none,
            state: String? = nil,
            sessionID: String? = nil,
            isSandbox: Bool = false,
            osVersion: String? = nil,
            appVersion: String? = nil,
            dictionaryRevision: Int? = nil,
            platform: String? = nil,
            device: String? = nil,
            deviceType: String? = nil,
            screenWidth: Int? = nil,
            locale: String? = nil,
            country: String? = nil
        ) {
            self.eventID = eventID
            self.type = type
            self.name = name
            self.properties = properties
            self.time = time
            self.screenTime = screenTime
            self.eventSequence = eventSequence
            self.sdkVersion = sdkVersion
            self.stamp = stamp
            self.state = state
            self.sessionID = sessionID
            self.isSandbox = isSandbox
            self.osVersion = osVersion
            self.appVersion = appVersion
            self.dictionaryRevision = dictionaryRevision
            self.platform = platform
            self.device = device
            self.deviceType = deviceType
            self.screenWidth = screenWidth
            self.locale = locale
            self.country = country
        }
    }
}
