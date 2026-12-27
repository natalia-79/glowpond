import Foundation

/// A parsed Server-Sent Event.
public struct ServerSentEvent: Equatable, Sendable {
    public var event: String
    public var data: String
    public var id: String?

    public init(event: String = "message", data: String, id: String? = nil) {
        self.event = event
        self.data = data
        self.id = id
    }
}

/// Incremental parser for the `text/event-stream` format used by ritual-stream.
public struct SSEParser: Sendable {
    private var pendingScalars: [Unicode.Scalar] = []
    private var eventName: String?
    private var dataLines: [String] = []
    private var lastID: String?

    public init() {}

    /// Feeds a chunk of stream text and returns any events completed by it.
    public mutating func feed(_ chunk: String) -> [ServerSentEvent] {
        // Work on Unicode scalars so CRLF (a single Swift Character) is split correctly.
        pendingScalars += Array(chunk.unicodeScalars)
        var events: [ServerSentEvent] = []
        var lineStart = 0
        var index = 0
        var consumed = 0
        while index < pendingScalars.count {
            let scalar = pendingScalars[index]
            if scalar == "\n" || scalar == "\r" {
                if scalar == "\r", index + 1 == pendingScalars.count {
                    break // Wait to see whether LF follows.
                }
                let line = String(String.UnicodeScalarView(pendingScalars[lineStart..<index]))
                var next = index + 1
                if scalar == "\r", pendingScalars[next] == "\n" {
                    next += 1
                }
                if let event = process(line: line) {
                    events.append(event)
                }
                index = next
                lineStart = next
                consumed = next
                continue
            }
            index += 1
        }
        pendingScalars.removeFirst(consumed)
        return events
    }

    /// Feeds raw UTF-8 bytes.
    public mutating func feed(_ data: Data) -> [ServerSentEvent] {
        feed(String(decoding: data, as: UTF8.self))
    }

    /// Parses a complete stream body.
    public static func parse(_ text: String) -> [ServerSentEvent] {
        var parser = SSEParser()
        var events = parser.feed(text)
        events += parser.finish()
        return events
    }

    /// Flushes a trailing event that was not terminated by a blank line.
    public mutating func finish() -> [ServerSentEvent] {
        var events: [ServerSentEvent] = []
        if !pendingScalars.isEmpty {
            var scalars = pendingScalars
            pendingScalars = []
            if scalars.last == "\r" { scalars.removeLast() }
            let line = String(String.UnicodeScalarView(scalars))
            if let event = process(line: line) { events.append(event) }
        }
        if let event = dispatch() { events.append(event) }
        return events
    }

    private mutating func process(line: String) -> ServerSentEvent? {
        if line.isEmpty {
            return dispatch()
        }
        if line.hasPrefix(":") {
            return nil
        }
        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[line.startIndex..<colon]
            value = line[line.index(after: colon)...]
            if value.hasPrefix(" ") { value = value.dropFirst() }
        } else {
            field = Substring(line)
            value = ""
        }
        switch field {
        case "event": eventName = String(value)
        case "data": dataLines.append(String(value))
        case "id": if !value.contains("\0") { lastID = String(value) }
        default: break
        }
        return nil
    }

    private mutating func dispatch() -> ServerSentEvent? {
        defer {
            eventName = nil
            dataLines = []
        }
        guard !dataLines.isEmpty else { return nil }
        return ServerSentEvent(event: eventName ?? "message", data: dataLines.joined(separator: "\n"), id: lastID)
    }
}

/// A decoded ritual-stream event.
public enum RitualStreamEvent: Equatable, Sendable {
    case phase(RitualPhaseEvent)
    case complete(RitualCompleteEvent)
    case unknown(ServerSentEvent)
}

extension RitualStreamEvent {
    public static func decode(_ event: ServerSentEvent) throws -> RitualStreamEvent {
        let data = Data(event.data.utf8)
        switch event.event {
        case "phase":
            return .phase(try ServiceCoding.decode(RitualPhaseEvent.self, from: data))
        case "complete":
            return .complete(try ServiceCoding.decode(RitualCompleteEvent.self, from: data))
        default:
            return .unknown(event)
        }
    }
}
