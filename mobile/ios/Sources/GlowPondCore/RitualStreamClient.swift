import Foundation

/// Client for the GlowPond Ritual Stream service (default port 8091).
public struct RitualStreamClient: Sendable {
    public static let defaultBaseURL = URL(string: "http://127.0.0.1:8091")!

    public let baseURL: URL
    private let transport: HTTPTransport

    public init(baseURL: URL = RitualStreamClient.defaultBaseURL, transport: HTTPTransport = URLSessionTransport()) {
        self.baseURL = baseURL
        self.transport = transport
    }

    private func send<T: Decodable>(
        _ type: T.Type,
        method: String,
        path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        accepting: Set<Int>
    ) async throws -> T {
        var headers = ["Accept": "application/json"]
        if body != nil { headers["Content-Type"] = "application/json" }
        let request = HTTPRequest(
            method: method,
            url: try ServiceCoding.join(baseURL: baseURL, path: path, query: query),
            headers: headers,
            body: body
        )
        let response = try await transport.send(request)
        try ServiceCoding.check(response, accepting: accepting)
        return try ServiceCoding.decode(type, from: response.body)
    }

    private static func sessionPath(_ id: String, _ suffix: String = "") throws -> String {
        let trimmed = id.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            throw ServiceClientError.invalidRequest("session id is required")
        }
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? trimmed
        return "/api/v1/sessions/\(encoded)\(suffix)"
    }

    /// `GET /api/v1/presets`
    public func presets() async throws -> [BreathPreset] {
        struct Envelope: Decodable { let presets: [BreathPreset] }
        return try await send(Envelope.self, method: "GET", path: "/api/v1/presets", accepting: [200]).presets
    }

    /// `POST /api/v1/sessions`
    public func startSession(preset: String, cycles: Int? = nil) async throws -> RitualSession {
        if let cycles, !(1...30).contains(cycles) {
            throw ServiceClientError.invalidRequest("cycles must be between 1 and 30")
        }
        let body = try ServiceCoding.encode(StartRitualRequest(preset: preset, cycles: cycles))
        return try await send(RitualSession.self, method: "POST", path: "/api/v1/sessions", body: body, accepting: [200, 201])
    }

    /// `GET /api/v1/sessions/{id}`
    public func session(id: String) async throws -> RitualSession {
        try await send(RitualSession.self, method: "GET", path: try Self.sessionPath(id), accepting: [200])
    }

    /// `POST /api/v1/sessions/{id}/complete`
    public func completeSession(id: String) async throws -> RitualSession {
        try await send(RitualSession.self, method: "POST", path: try Self.sessionPath(id, "/complete"), accepting: [200])
    }

    /// `GET /api/v1/sessions/{id}/stream?max_events=N`.
    ///
    /// `maxEvents` asks the server to close the stream after N phase events, so the
    /// response can be collected and decoded as a finite list.
    public func collectStream(sessionId: String, maxEvents: Int) async throws -> [RitualStreamEvent] {
        guard maxEvents >= 1 else {
            throw ServiceClientError.invalidRequest("max_events must be at least 1")
        }
        let request = HTTPRequest(
            method: "GET",
            url: try ServiceCoding.join(
                baseURL: baseURL,
                path: try Self.sessionPath(sessionId, "/stream"),
                query: [URLQueryItem(name: "max_events", value: String(maxEvents))]
            ),
            headers: ["Accept": "text/event-stream"]
        )
        let response = try await transport.send(request)
        try ServiceCoding.check(response, accepting: [200])
        return try SSEParser.parse(String(decoding: response.body, as: UTF8.self)).map(RitualStreamEvent.decode)
    }

    /// `POST /api/v1/schedules/evaluate`
    public func evaluateSchedule(_ body: ScheduleEvaluationRequest) async throws -> ScheduleDecision {
        try await send(
            ScheduleDecision.self,
            method: "POST",
            path: "/api/v1/schedules/evaluate",
            body: try ServiceCoding.encode(body),
            accepting: [200]
        )
    }
}
