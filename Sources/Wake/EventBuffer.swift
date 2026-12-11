import Foundation

/// The upload-ready subset of an envelope.
struct BufferedEvent: Codable, Sendable, Equatable {
    let eventID: String
    let type: Wake.EventType
    let name: String
    let properties: String?
    let time: Date
    let screenTime: TimeInterval
    let eventSequence: Int
    let experience: String?
    let experienceID: String?
    let parentID: String?
    let mark: Wake.Mark?
    let state: String?
    let sessionID: String?
    let isSandbox: Bool
    let osVersion: String?
    let appVersion: String?
    let dictionaryRevision: Int?
    let platform: String?
    let device: String?
    let deviceType: String?
    let screenWidth: Int?
    let locale: String?
    let country: String?

    init(_ e: Wake.Envelope) {
        eventID = e.eventID
        type = e.type
        name = e.name
        properties = e.properties
        time = e.time
        screenTime = e.screenTime
        eventSequence = e.eventSequence
        experience = e.stamp.experience
        experienceID = e.stamp.experienceID
        parentID = e.stamp.parentID
        mark = e.stamp.mark
        state = e.state
        sessionID = e.sessionID
        isSandbox = e.isSandbox
        osVersion = e.osVersion
        appVersion = e.appVersion
        dictionaryRevision = e.dictionaryRevision
        platform = e.platform
        device = e.device
        deviceType = e.deviceType
        screenWidth = e.screenWidth
        locale = e.locale
        country = e.country
    }
}

/// Durable first-in, first-out event queue. Events are removed only on a confirmed server
/// ack, or when the size cap evicts the oldest.
protocol EventBuffer: AnyObject, Sendable {
    func append(_ event: BufferedEvent)
    func peek(limit: Int) -> [BufferedEvent]
    /// Removes from the front of the queue while events are in `ids`, stopping at the
    /// first that isn't. The front may already have moved past some of them, if the size
    /// cap evicted them after they were peeked.
    func remove(ids: [String])
    func removeAll()
    var count: Int { get }
}

/// One JSON event per line, appended to a file, with a sidecar holding the offset of the
/// oldest unsent line. Appending and acknowledging both cost the same however large the
/// queue is. Consumed lines are reclaimed occasionally, by rewriting what remains.
///
/// A crash can only cause a repeat upload, which ingest merges, never a lost event. A line
/// torn by a crash mid-append fails to decode and is skipped.
final class FileEventBuffer: EventBuffer, @unchecked Sendable {
    static let defaultMaxBytes: UInt64 = 32 * 1024 * 1024
    private static let compactionThreshold: UInt64 = 1024 * 1024
    private static let newline = UInt8(ascii: "\n")

    private let url: URL
    private let headURL: URL
    private let maxBytes: UInt64
    private let lock = NSLock()
    private var checkedTail = false

    init(fileURL: URL, maxBytes: UInt64 = FileEventBuffer.defaultMaxBytes) {
        url = fileURL
        headURL = fileURL.appendingPathExtension("head")
        self.maxBytes = maxBytes
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    static func makeDefault() -> FileEventBuffer {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return FileEventBuffer(fileURL: base.appendingPathComponent("app.realwake/events.jsonl"))
    }

    func append(_ event: BufferedEvent) {
        guard var line = try? JSONEncoder().encode(event) else { return }
        line.append(Self.newline)

        lock.lock(); defer { lock.unlock() }
        evictIfNeeded(toFit: UInt64(line.count))
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return }
        endTornLine(handle: handle, end: end)
        try? handle.write(contentsOf: line)
    }

    func peek(limit: Int) -> [BufferedEvent] {
        lock.lock(); defer { lock.unlock() }
        var events: [BufferedEvent] = []
        forEachLine(from: head()) { _, line in
            if let event = decode(line) { events.append(event) }
            return events.count < limit
        }
        return events
    }

    func remove(ids: [String]) {
        lock.lock(); defer { lock.unlock() }
        let drop = Set(ids)
        var newHead = head()
        forEachLine(from: newHead) { end, line in
            if let event = decode(line), !drop.contains(event.eventID) { return false }
            newHead = end
            return true
        }
        setHead(newHead)
        compactIfNeeded()
    }

    func removeAll() {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: headURL)
        checkedTail = false
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        var total = 0
        forEachLine(from: head()) { _, line in
            if decode(line) != nil { total += 1 }
            return true
        }
        return total
    }

    // MARK: Storage (lock held)

    private func decode(_ line: Data) -> BufferedEvent? {
        try? JSONDecoder().decode(BufferedEvent.self, from: line)
    }

    // By seeking, because Apple asks apps to declare a reason for reading file attributes.
    private func fileSize() -> UInt64 {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? handle.close() }
        return (try? handle.seekToEnd()) ?? 0
    }

    private func head() -> UInt64 {
        guard let data = try? Data(contentsOf: headURL),
              let text = String(data: data, encoding: .utf8),
              let offset = UInt64(text),
              offset <= fileSize()
        else { return 0 }
        return offset
    }

    private func setHead(_ offset: UInt64) {
        try? Data(String(offset).utf8).write(to: headURL, options: .atomic)
    }

    /// Calls `body` with each complete line from `offset` and the offset just past it,
    /// until `body` returns false. A partial last line isn't complete yet.
    private func forEachLine(from offset: UInt64, _ body: (UInt64, Data) -> Bool) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil else { return }

        var position = offset
        var pending = Data()
        while let chunk = try? handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
            pending.append(chunk)
            var start = pending.startIndex
            while let end = pending[start...].firstIndex(of: Self.newline) {
                position += UInt64(end - start + 1)
                guard body(position, pending[start..<end]) else { return }
                start = pending.index(after: end)
            }
            pending = Data(pending[start...])
        }
    }

    /// Writes a newline first if the file ends mid-line, so a line torn by a crash can't
    /// swallow the next event. Only the first append after launch can find one.
    private func endTornLine(handle: FileHandle, end: UInt64) {
        guard !checkedTail else { return }
        checkedTail = true
        guard end > 0,
              let reader = try? FileHandle(forReadingFrom: url),
              (try? reader.seek(toOffset: end - 1)) != nil,
              let last = try? reader.read(upToCount: 1)
        else { return }
        try? reader.close()
        if last.first != Self.newline {
            try? handle.write(contentsOf: Data([Self.newline]))
        }
    }

    /// Drops the oldest events to make room, keeping recording going. A quarter of the cap
    /// goes at once, so this doesn't rerun on every append once the queue is full.
    private func evictIfNeeded(toFit incoming: UInt64) {
        let start = head()
        let size = fileSize()
        guard size - start + incoming > maxBytes else { return }

        let target = start + max(maxBytes / 4, incoming)
        var newHead = start
        var evicted = 0
        forEachLine(from: start) { end, _ in
            newHead = end
            evicted += 1
            return end < target
        }
        setHead(newHead)
        Diag.error("the event buffer is full: dropped the oldest \(evicted) event(s)")
        compactIfNeeded()
    }

    /// Reclaims consumed lines once they outweigh what remains. The head resets before the
    /// file is replaced, so a crash between the two re-sends events rather than losing them.
    private func compactIfNeeded() {
        let start = head()
        let size = fileSize()
        guard start > 0 else { return }

        if start >= size {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: headURL)
            checkedTail = false
            return
        }
        guard start >= Self.compactionThreshold, start >= size - start else { return }

        guard let reader = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? reader.close() }
        guard (try? reader.seek(toOffset: start)) != nil,
              let remaining = try? reader.readToEnd()
        else { return }
        let temporary = url.appendingPathExtension("tmp")
        guard (try? remaining.write(to: temporary, options: .atomic)) != nil else { return }
        setHead(0)
        _ = try? FileManager.default.replaceItemAt(url, withItemAt: temporary)
    }
}
