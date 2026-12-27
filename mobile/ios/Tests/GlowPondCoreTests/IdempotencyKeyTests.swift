import XCTest
@testable import GlowPondCore

/// Sanctuary stand-in that honors Idempotency-Key the way the Sanctuary API does.
final class IdempotentFakeSanctuary: @unchecked Sendable {
    var calmByDay: [String: Int64] = [:]
    var reflectionCount = 0
    var comfortUpdates = 0
    var stored: [String: (fingerprint: String, status: Int, body: String)] = [:]
    var keysSeen: [String] = []
    var postsWithoutKey = 0
    /// Drop the response after applying the write, leaving the key completed server-side.
    var dropResponseAfterApply = false
    /// Respond 409 as if an earlier attempt with the same key were still processing.
    var respondInProgressOnce = false
    var respondMismatch = false

    private func fingerprint(_ request: HTTPRequest) -> String {
        request.method + " " + request.url.path + " " + String(decoding: request.body ?? Data(), as: UTF8.self)
    }

    func transport() -> StubTransport {
        StubTransport { [self] request in
            let path = request.url.path
            let isWrite = request.method == "POST" || request.method == "PUT"
            guard isWrite else {
                if path.hasSuffix("/sessions") {
                    let items = calmByDay.sorted { $0.key > $1.key }.map { day, ms in
                        "{\"id\":1,\"profile_id\":1,\"session_day\":\"\(day)\",\"intention_text\":\"\",\"target_minutes\":5,\"calm_ms\":\(ms),\"completed\":false,\"scene\":\"mist\"}"
                    }
                    return jsonResponse(200, "{\"sessions\":[\(items.joined(separator: ","))]}")
                }
                if path.hasSuffix("/reflections") {
                    return jsonResponse(200, "{\"reflections\":[]}")
                }
                return jsonResponse(404, "{\"error\":\"not found\"}")
            }

            guard let key = request.headers["Idempotency-Key"] else {
                postsWithoutKey += 1
                return apply(request)
            }
            keysSeen.append(key)
            if respondMismatch { return jsonResponse(422, "{\"error\":\"Idempotency-Key was already used with a different request\"}") }
            if respondInProgressOnce {
                respondInProgressOnce = false
                return jsonResponse(409, "{\"error\":\"A request with this Idempotency-Key is still being processed\"}")
            }
            if let previous = stored[key] {
                if previous.fingerprint != fingerprint(request) {
                    return jsonResponse(422, "{\"error\":\"Idempotency-Key was already used with a different request\"}")
                }
                return HTTPResponse(
                    statusCode: previous.status,
                    headers: ["Content-Type": "application/json", "Idempotency-Replayed": "true"],
                    body: Data(previous.body.utf8)
                )
            }
            let response = apply(request)
            stored[key] = (fingerprint(request), response.statusCode, String(decoding: response.body, as: UTF8.self))
            if dropResponseAfterApply {
                dropResponseAfterApply = false
                throw ServiceClientError.transport("connection dropped after write")
            }
            return response
        }
    }

    private func apply(_ request: HTTPRequest) -> HTTPResponse {
        let path = request.url.path
        if path.hasSuffix("/sessions") {
            let body = bodyJSON(request)
            let day = body["session_day"] as? String ?? ""
            calmByDay[day, default: 0] += Int64(body["calm_ms_delta"] as? Int ?? 0)
            return jsonResponse(200, sessionJSON)
        }
        if path.hasSuffix("/reflections") {
            reflectionCount += 1
            return jsonResponse(201, "{\"id\":1,\"profile_id\":1,\"session_day\":\"2026-12-26\",\"mood_tag\":\"calm\",\"note_text\":\"ok\"}")
        }
        if path.hasSuffix("/comfort") {
            comfortUpdates += 1
            return jsonResponse(200, "{\"profile_id\":1,\"motion\":\"still\",\"theme\":\"mist\",\"text_density\":\"standard\",\"reduce_motion_override\":true}")
        }
        return jsonResponse(404, "{\"error\":\"not found\"}")
    }
}

final class IdempotencyKeyTests: XCTestCase {
    func testEnqueueAssignsStableKeyThatSurvivesPersistence() throws {
        var queue = OfflineSyncQueue()
        let calm = queue.enqueue(profileId: 1, .recordCalm(RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 60_000)), id: "entry-a")
        let note = queue.enqueue(profileId: 1, .addReflection(AddReflectionRequest(sessionDay: "2026-12-26", noteText: "Quiet")))
        XCTAssertEqual(calm.effectiveIdempotencyKey, "entry-a")
        XCTAssertFalse(note.effectiveIdempotencyKey.isEmpty)
        XCTAssertNotEqual(calm.effectiveIdempotencyKey, note.effectiveIdempotencyKey)

        let restored = try OfflineSyncQueue.decode(try queue.encoded())
        XCTAssertEqual(restored.entries.map(\.effectiveIdempotencyKey), queue.entries.map(\.effectiveIdempotencyKey))
        let json = String(decoding: try queue.encoded(), as: UTF8.self)
        XCTAssertTrue(json.contains("idempotency_key"), json)
    }

    func testLegacyQueueWithoutKeysFallsBackToEntryId() throws {
        let legacy = """
        {"entries":[{"id":"legacy-1","profile_id":1,"sequence":1,"attempts":1,"delivery_uncertain":true,
          "mutation":{"record_calm":{"_0":{"session_day":"2026-12-26","calm_ms_delta":60000}}}}],"next_sequence":2,"max_attempts":5}
        """
        let queue = try OfflineSyncQueue.decode(Data(legacy.utf8))
        XCTAssertEqual(queue.entries.count, 1)
        XCTAssertNil(queue.entries[0].idempotencyKey)
        XCTAssertEqual(queue.entries[0].effectiveIdempotencyKey, "legacy-1")
    }

    func testClientSendsIdempotencyKeyAndValidatesIt() async throws {
        let stub = StubTransport { _ in jsonResponse(200, sessionJSON) }
        let client = SanctuarySyncClient(transport: stub)
        try await client.recordCalm(profileId: 1, RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 1_000), idempotencyKey: "key-1")
        try await client.recordCalm(profileId: 1, RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 1_000))
        XCTAssertEqual(stub.requests[0].headers["Idempotency-Key"], "key-1")
        XCTAssertNil(stub.requests[1].headers["Idempotency-Key"])

        do {
            try await client.addReflection(profileId: 1, AddReflectionRequest(sessionDay: "2026-12-26", noteText: "Hi"), idempotencyKey: "bad key")
            XCTFail("expected invalid key to be rejected")
        } catch let error as ServiceClientError {
            guard case .invalidRequest = error else { return XCTFail("unexpected \(error)") }
        }
        XCTAssertEqual(stub.requests.count, 2)
    }

    func testRetryAfterLostResponseReplaysInsteadOfDoubleCounting() async {
        let server = IdempotentFakeSanctuary()
        server.dropResponseAfterApply = true
        let client = SanctuarySyncClient(transport: server.transport())
        var queue = OfflineSyncQueue()
        let entry = queue.enqueue(profileId: 1, .recordCalm(RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 60_000)), id: "calm-1")

        let first = await queue.flush(using: client)
        XCTAssertTrue(first.stoppedByConnectivity)
        XCTAssertEqual(server.calmByDay["2026-12-26"], 60_000)

        // Another device adds calm time, so the baseline heuristic alone could not
        // tell whether this entry landed; the idempotency key makes the retry safe.
        server.calmByDay["2026-12-26"] = 75_000
        let second = await queue.flush(using: client)
        XCTAssertEqual(second.delivered, 1)
        XCTAssertTrue(queue.isEmpty)
        XCTAssertEqual(server.calmByDay["2026-12-26"], 75_000)
        XCTAssertEqual(server.keysSeen, [entry.effectiveIdempotencyKey, entry.effectiveIdempotencyKey])
    }

    func testReflectionRetryAfterLostResponseStoresNoteOnce() async {
        let server = IdempotentFakeSanctuary()
        server.dropResponseAfterApply = true
        let client = SanctuarySyncClient(transport: server.transport())
        var queue = OfflineSyncQueue()
        queue.enqueue(profileId: 1, .addReflection(AddReflectionRequest(sessionDay: "2026-12-26", noteText: "Soft rain")))

        _ = await queue.flush(using: client)
        let second = await queue.flush(using: client)
        XCTAssertEqual(second.delivered, 1)
        XCTAssertEqual(server.reflectionCount, 1)
        XCTAssertEqual(Set(server.keysSeen).count, 1)
    }

    func testInProgressConflictIsRetriedWithSameKey() async {
        let server = IdempotentFakeSanctuary()
        server.respondInProgressOnce = true
        let client = SanctuarySyncClient(transport: server.transport())
        var queue = OfflineSyncQueue()
        queue.enqueue(profileId: 1, .updateComfort(UpdateComfortRequest(motion: .still)), id: "comfort-1")

        let first = await queue.flush(using: client)
        XCTAssertTrue(first.stoppedByConnectivity)
        XCTAssertEqual(first.rejected.count, 0)
        XCTAssertEqual(queue.entries.first?.attempts, 1)

        let second = await queue.flush(using: client)
        XCTAssertEqual(second.delivered, 1)
        XCTAssertEqual(server.comfortUpdates, 1)
        XCTAssertEqual(server.keysSeen, ["comfort-1", "comfort-1"])
    }

    func testKeyMismatchIsRejectedAndDropped() async {
        let server = IdempotentFakeSanctuary()
        server.respondMismatch = true
        let client = SanctuarySyncClient(transport: server.transport())
        var queue = OfflineSyncQueue()
        queue.enqueue(profileId: 1, .recordCalm(RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 1_000)), id: "mismatch")

        let report = await queue.flush(using: client)
        XCTAssertEqual(report.rejected.map(\.id), ["mismatch"])
        XCTAssertFalse(report.stoppedByConnectivity)
        XCTAssertTrue(queue.isEmpty)
    }
}
