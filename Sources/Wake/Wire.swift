import Foundation

enum Wire {

    static func authHeaders(apiKey: String) -> [String: String] {
        [
            "Authorization": "Bearer \(apiKey)",
            "Content-Type": "application/json",
        ]
    }

    static func eventsBody(
        installID: String,
        sdk: String = Wake.sdk,
        sdkVersion: String,
        events: [BufferedEvent],
        sentAt: Date = Date()
    ) throws -> Data {
        // Milliseconds, which the event store keeps; whole seconds would blur the time
        // between events logged close together.
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let wireEvents: [[String: Any]] = events.map { e in
            var d: [String: Any] = [
                "event_id": e.eventID,
                "type": e.type.rawValue,
                "name": e.name,
                "time": iso.string(from: e.time),
                "screen_time": e.screenTime,
                "event_sequence": e.eventSequence,
                "is_sandbox": e.isSandbox,
            ]
            if let v = e.experience { d["experience"] = v }
            if let v = e.experienceID { d["experience_id"] = v }
            if let v = e.parentID { d["parent_id"] = v }
            if let v = e.mark { d["mark"] = v.rawValue }
            if let v = object(e.properties) { d["properties"] = v }
            if let v = object(e.state) { d["state"] = v }
            if let v = e.sessionID { d["session_id"] = v }
            if let v = e.appVersion { d["app_version"] = v }
            if let v = e.dictionaryRevision { d["dictionary_revision"] = v }
            if let v = e.platform { d["platform"] = v }
            if let v = e.osVersion { d["os_version"] = v }
            if let v = e.device { d["device"] = v }
            if let v = e.deviceType { d["device_type"] = v }
            if let v = e.screenWidth { d["screen_width"] = v }
            if let v = e.locale { d["locale"] = v }
            if let v = e.country { d["country"] = v }
            return d
        }
        let body: [String: Any] = [
            "sdk": sdk,
            "sdk_version": sdkVersion,
            "install_id": installID,
            // This device's clock as the upload leaves. Ingest compares it with its own
            // to tell how far off the clock is, and corrects each event's time by that.
            "sent_at": iso.string(from: sentAt),
            "events": wireEvents,
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    static func erasureBody(installID: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["install_id": installID])
    }

    private static func object(_ json: String?) -> Any? {
        guard let data = json?.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
}
