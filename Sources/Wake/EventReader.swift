import Foundation

/// Reads an app's event or state through `Encodable`, so the compiler writes the reading
/// code and it works whatever the app's reflection settings are.
///
/// An enum case encodes as `{"unitsPicked":{"units":"metric"}}`: the only top-level key is
/// the event's name, and what's inside it is the event's properties. Names stay exactly as
/// the app writes them, and property and state names become snake_case.
enum EventReader {

    struct Event: Equatable {
        let name: String
        /// A JSON object, or nil when the event has no properties.
        let properties: String?
    }

    static func read(_ event: some Encodable) -> Event? {
        guard let object = encoded(event, keepingTopLevelKeys: true) else { return nil }

        // An enum with string raw values encodes as just that string.
        if let name = object as? String {
            return Event(name: name, properties: nil)
        }
        guard let dictionary = object as? [String: Any],
              dictionary.count == 1,
              let (name, inner) = dictionary.first,
              let values = inner as? [String: Any]
        else {
            Diag.error("`\(type(of: event))` isn't an enum, so it can't be logged as an event")
            return nil
        }
        return Event(name: name, properties: json(values, of: name))
    }

    /// An event a wrapping package logs by name, with its values under the labels it gave them.
    static func read(name: String, values: [String: Any]) -> Event? {
        guard !name.isEmpty else {
            Diag.error("an event needs a name: not recorded")
            return nil
        }
        guard !name.hasPrefix("$") else {
            Diag.error("`\(name)` starts with $, which is for Wake's own events: not recorded")
            return nil
        }
        return Event(name: name, properties: json(cleaned(values), of: name))
    }

    /// State a wrapping package gives as labeled values, as a JSON object, or nil when it's empty.
    static func readState(values: [String: Any]) -> String? {
        json(cleaned(values), of: "state")
    }

    /// The app's state as a JSON object, or nil when it's empty or can't be read.
    static func readState(_ state: some Encodable) -> String? {
        guard let object = encoded(state, keepingTopLevelKeys: false) else { return nil }
        guard let values = object as? [String: Any] else {
            Diag.error("`\(type(of: state))` isn't a struct of values, so it can't be used as state")
            return nil
        }
        return json(values, of: "state")
    }

    static func snakeCased(_ key: String) -> String {
        let characters = Array(key)
        var out = ""
        for (i, c) in characters.enumerated() {
            guard c.isUppercase else {
                out.append(c)
                continue
            }
            let previous = i > 0 ? characters[i - 1] : nil
            let afterLowercase = previous.map { !$0.isUppercase && $0 != "_" } ?? false
            let endsAcronym = previous?.isUppercase == true && i + 1 < characters.count && characters[i + 1].isLowercase
            if afterLowercase || endsAcronym { out.append("_") }
            out.append(contentsOf: c.lowercased())
        }
        return out
    }

    // MARK: Helpers

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private static func encoded(_ value: some Encodable, keepingTopLevelKeys: Bool) -> Any? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        // JSON has no NaN or infinity, so they're encoded as a marker the value check drops,
        // which keeps the rest of the event.
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: nonFinite, negativeInfinity: nonFinite, nan: nonFinite
        )
        encoder.keyEncodingStrategy = .custom { path in
            let key = path.last?.stringValue ?? ""
            return Key(stringValue: keepingTopLevelKeys && path.count == 1 ? key : snakeCased(key))
        }
        do {
            let data = try encoder.encode(value)
            return try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        } catch {
            Diag.error("`\(type(of: value))` couldn't be encoded, so it wasn't recorded: \(error.localizedDescription)")
            return nil
        }
    }

    /// Ingest drops an event holding a value it can't store, so an unusable value is
    /// dropped here instead, which keeps the event.
    private static func json(_ values: [String: Any], of owner: String) -> String? {
        var kept: [String: Any] = [:]
        for (key, value) in values {
            if isUnlabeled(key) {
                Diag.error("`\(owner)` has an unlabeled value, which has no property name: dropped")
            } else if !isStorable(value) {
                Diag.error("`\(owner)`'s `\(key)` isn't a string, finite number, bool or array of those: dropped")
            } else {
                kept[key] = value
            }
        }
        guard !kept.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: kept, options: .sortedKeys)
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Labels in snake_case, and a NaN or infinite number, which JSON can't hold, as the marker
    /// the value check drops.
    private static func cleaned(_ values: [String: Any]) -> [String: Any] {
        func finite(_ value: Any) -> Any {
            if let array = value as? [Any] { return array.map(finite) }
            if let number = value as? NSNumber, !number.doubleValue.isFinite { return nonFinite }
            return value
        }
        return Dictionary(values.map { (snakeCased($0.key), finite($0.value)) }, uniquingKeysWith: { first, _ in first })
    }

    /// An unlabeled associated value encodes as `_0`, `_1` and so on.
    private static func isUnlabeled(_ key: String) -> Bool {
        key.hasPrefix("_") && Int(key.dropFirst()) != nil
    }

    private static func isStorable(_ value: Any) -> Bool {
        if let array = value as? [Any] { return array.allSatisfy(isPrimitive) }
        return isPrimitive(value)
    }

    private static func isPrimitive(_ value: Any) -> Bool {
        if let text = value as? String { return text != nonFinite }
        return value is NSNumber
    }

    /// What a NaN or infinite number encodes as. Plain text, because the encoder writes a
    /// control character inside an array unescaped, which isn't JSON.
    private static let nonFinite = "__wake_non_finite_number__"
}
