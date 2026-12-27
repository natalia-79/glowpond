import Foundation

/// Client for the GlowPond Sanctuary Sync & Reflection API (default port 8090).
public struct SanctuarySyncClient: Sendable {
    public static let defaultBaseURL = URL(string: "http://127.0.0.1:8090")!

    public let baseURL: URL
    private let transport: HTTPTransport

    public init(baseURL: URL = SanctuarySyncClient.defaultBaseURL, transport: HTTPTransport = URLSessionTransport()) {
        self.baseURL = baseURL
        self.transport = transport
    }

    private func request<Body: Encodable>(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: Body?,
        headers: [String: String] = [:]
    ) throws -> HTTPRequest {
        var headers = headers
        headers["Accept"] = "application/json"
        var data: Data?
        if let body {
            data = try ServiceCoding.encode(body)
            headers["Content-Type"] = "application/json"
        }
        return HTTPRequest(
            method: method,
            url: try ServiceCoding.join(baseURL: baseURL, path: path, query: query),
            headers: headers,
            body: data
        )
    }

    private func get(_ path: String, query: [URLQueryItem] = []) throws -> HTTPRequest {
        try request("GET", path, query: query, body: Optional<SyncRequest>.none)
    }

    /// Header carrying a stable key so the server can replay a retried write.
    public static let idempotencyHeader = "Idempotency-Key"

    private static func idempotencyHeaders(_ key: String?) throws -> [String: String] {
        guard let key else { return [:] }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 255,
              trimmed.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value < 0x7F }) else {
            throw ServiceClientError.invalidRequest("idempotency key must be 1 to 255 visible ASCII characters without spaces")
        }
        return [idempotencyHeader: trimmed]
    }

    private static func profilePath(_ profileId: Int, _ suffix: String = "") throws -> String {
        guard profileId > 0 else {
            throw ServiceClientError.invalidRequest("profile id must be positive")
        }
        return "/api/v1/profiles/\(profileId)\(suffix)"
    }

    /// `GET /healthz`
    public func isHealthy() async throws -> Bool {
        let response = try await transport.send(try get("/healthz"))
        return response.statusCode == 200
    }

    /// `GET /api/v1/profiles/{id}`
    public func profile(id: Int) async throws -> RemoteProfile {
        let response = try await transport.send(try get(try Self.profilePath(id)))
        try ServiceCoding.check(response, accepting: [200])
        return try ServiceCoding.decode(RemoteProfile.self, from: response.body)
    }

    /// `GET /api/v1/profiles/{id}/sessions`
    public func sessions(profileId: Int, limit: Int = 30) async throws -> [RemoteLotusSession] {
        struct Envelope: Decodable { let sessions: [RemoteLotusSession] }
        let path = try Self.profilePath(profileId, "/sessions")
        let response = try await transport.send(try get(path, query: [URLQueryItem(name: "limit", value: String(limit))]))
        try ServiceCoding.check(response, accepting: [200])
        return try ServiceCoding.decode(Envelope.self, from: response.body).sessions
    }

    /// `POST /api/v1/profiles/{id}/sessions`
    @discardableResult
    ///
    /// Pass the same `idempotencyKey` on every retry of one logical write so the
    /// server applies the calm-time delta only once.
    public func recordCalm(
        profileId: Int,
        _ body: RecordCalmRequest,
        idempotencyKey: String? = nil
    ) async throws -> RemoteLotusSession {
        guard DayKey.isValid(body.sessionDay) else {
            throw ServiceClientError.invalidRequest("session_day must use YYYY-MM-DD format")
        }
        guard body.calmMsDelta >= 0, body.calmMsDelta <= LotusGoal.maxDailyMilliseconds else {
            throw ServiceClientError.invalidRequest("calm_ms_delta must be between 0 and 24 hours")
        }
        if let intention = body.intentionText, intention.count > LotusGoal.maxIntentionLength {
            throw ServiceClientError.invalidRequest("intention_text must be at most 40 characters")
        }
        let path = try Self.profilePath(profileId, "/sessions")
        let headers = try Self.idempotencyHeaders(idempotencyKey)
        let response = try await transport.send(try request("POST", path, body: body, headers: headers))
        try ServiceCoding.check(response, accepting: [200, 201])
        return try ServiceCoding.decode(RemoteLotusSession.self, from: response.body)
    }

    /// `GET /api/v1/profiles/{id}/reflections`
    public func reflections(profileId: Int, limit: Int = 20) async throws -> [RemoteReflection] {
        struct Envelope: Decodable { let reflections: [RemoteReflection] }
        let path = try Self.profilePath(profileId, "/reflections")
        let response = try await transport.send(try get(path, query: [URLQueryItem(name: "limit", value: String(limit))]))
        try ServiceCoding.check(response, accepting: [200])
        return try ServiceCoding.decode(Envelope.self, from: response.body).reflections
    }

    /// `POST /api/v1/profiles/{id}/reflections`
    @discardableResult
    ///
    /// Pass the same `idempotencyKey` on every retry of one logical write so the
    /// server stores the reflection only once.
    public func addReflection(
        profileId: Int,
        _ body: AddReflectionRequest,
        idempotencyKey: String? = nil
    ) async throws -> RemoteReflection {
        guard DayKey.isValid(body.sessionDay) else {
            throw ServiceClientError.invalidRequest("session_day must use YYYY-MM-DD format")
        }
        let trimmed = body.noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 280 else {
            throw ServiceClientError.invalidRequest("note_text must be 1 to 280 characters")
        }
        let path = try Self.profilePath(profileId, "/reflections")
        let headers = try Self.idempotencyHeaders(idempotencyKey)
        let response = try await transport.send(try request("POST", path, body: body, headers: headers))
        try ServiceCoding.check(response, accepting: [200, 201])
        return try ServiceCoding.decode(RemoteReflection.self, from: response.body)
    }

    /// `PUT /api/v1/profiles/{id}/comfort`
    @discardableResult
    public func updateComfort(
        profileId: Int,
        _ body: UpdateComfortRequest,
        idempotencyKey: String? = nil
    ) async throws -> RemoteComfort {
        let path = try Self.profilePath(profileId, "/comfort")
        let headers = try Self.idempotencyHeaders(idempotencyKey)
        let response = try await transport.send(try request("PUT", path, body: body, headers: headers))
        try ServiceCoding.check(response, accepting: [200])
        return try ServiceCoding.decode(RemoteComfort.self, from: response.body)
    }

    /// `GET /api/v1/profiles/{id}/export`
    public func exportProfile(profileId: Int) async throws -> SanctuaryExport {
        let path = try Self.profilePath(profileId, "/export")
        let response = try await transport.send(try get(path))
        try ServiceCoding.check(response, accepting: [200])
        return try ServiceCoding.decode(SanctuaryExport.self, from: response.body)
    }

    /// `POST /api/v1/profiles/{id}/sync`.
    ///
    /// When `knownStateHash` is supplied it is sent as `If-None-Match`. A `304 Not Modified`
    /// response is reported as an unchanged result with no snapshot.
    public func sync(profileId: Int, _ body: SyncRequest) async throws -> SyncResult {
        let device = body.deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !device.isEmpty, device.count <= 80 else {
            throw ServiceClientError.invalidRequest("device_id must be 1 to 80 characters")
        }
        guard body.clientRevision >= 0 else {
            throw ServiceClientError.invalidRequest("client_revision must be non-negative")
        }
        var headers: [String: String] = [:]
        if let known = body.knownStateHash, !known.isEmpty {
            headers["If-None-Match"] = "\"\(known)\""
        }
        let path = try Self.profilePath(profileId, "/sync")
        let response = try await transport.send(try request("POST", path, body: body, headers: headers))
        if response.statusCode == 304 {
            let hash = (response.header("ETag") ?? body.knownStateHash ?? "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            return SyncResult(
                stateHash: hash,
                unchanged: true,
                checkpoint: SyncCheckpoint(
                    profileId: profileId,
                    deviceId: device,
                    platform: body.platform.rawValue,
                    clientRevision: body.clientRevision,
                    stateHash: hash,
                    lastSyncedAt: nil
                ),
                snapshot: nil
            )
        }
        try ServiceCoding.check(response, accepting: [200])
        return try ServiceCoding.decode(SyncResult.self, from: response.body)
    }
}
