import Foundation

/// IDs for events, experiences and sessions: UUIDs of version 7 (RFC 9562), which begin
/// with the time they were made, in milliseconds. Rows the event store sorts by ID then
/// sit in time order, so a query for a few days reads only those days.
enum TimeOrderedID {

    static func make(now: Date = Date()) -> String {
        var generator = SystemRandomNumberGenerator()
        return make(now: now, random: (generator.next(), generator.next()))
    }

    /// 48 bits of time, then random bits, with the version and variant set where the
    /// standard puts them.
    static func make(now: Date, random: (UInt64, UInt64)) -> String {
        let milliseconds = UInt64(max(0, (now.timeIntervalSince1970 * 1000).rounded()))
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<6 {
            bytes[i] = UInt8(truncatingIfNeeded: milliseconds >> UInt64(8 * (5 - i)))
        }
        for i in 0..<2 {
            bytes[6 + i] = UInt8(truncatingIfNeeded: random.0 >> UInt64(8 * i))
        }
        for i in 0..<8 {
            bytes[8 + i] = UInt8(truncatingIfNeeded: random.1 >> UInt64(8 * i))
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x70
        bytes[8] = (bytes[8] & 0x3F) | 0x80

        let uuid = UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
        return uuid.uuidString
    }
}
