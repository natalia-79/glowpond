import XCTest
@testable import GlowPondCore

/// Scripted transport that records requests and replays queued responses.
final class StubTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [HTTPRequest] = []
    var handler: (HTTPRequest) throws -> HTTPResponse

    init(_ handler: @escaping (HTTPRequest) throws -> HTTPResponse) {
        self.handler = handler
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.lock()
        requests.append(request)
        lock.unlock()
        return try handler(request)
    }
}

func jsonResponse(_ status: Int, _ json: String, headers: [String: String] = [:]) -> HTTPResponse {
    HTTPResponse(statusCode: status, headers: headers, body: Data(json.utf8))
}

func bodyJSON(_ request: HTTPRequest) -> [String: Any] {
    guard let body = request.body,
          let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return [:] }
    return object
}

let sessionJSON = """
{"id":1,"profile_id":1,"session_day":"2026-12-26","intention_text":"Slow down","target_minutes":5,"calm_ms":120000,"completed":false,"scene":"dawn","created_at":"2026-12-26T10:00:00Z","updated_at":"2026-12-26T10:05:00Z","progress_ratio":0.4,"lotus_stage":"Unfurling"}
"""

let exportJSON = """
{"schema_version":"glowpond.sanctuary.v1",
 "profile":{"id":1,"display_name":"Natalia","preferred_scene":"dawn","daily_target_minutes":5,"days_visited":4,"last_visit_day":"2026-12-26","welcomed":true,
   "comfort":{"motion":"gentle","theme":"paper","text_density":"spacious","reduce_motion_override":false,"updated_at":"2026-12-26T10:00:00Z"},
   "intentions":[],"summary":null,"latest_progress":null},
 "sessions":[\(sessionJSON)],
 "reflections":[{"id":3,"profile_id":1,"session_day":"2026-12-26","mood_tag":"grateful","note_text":"Warm tea","created_at":"2026-12-26T10:06:00Z"}],
 "sound_presets":[{"id":1,"profile_id":null,"name":"Still Water","pad_volume":40,"water_volume":30,"chime_volume":20,"is_default":true}]}
"""

final class SanctuarySyncClientTests: XCTestCase {
    func testDecodesExportSnapshotWithSnakeCaseKeys() async throws {
        let stub = StubTransport { _ in jsonResponse(200, exportJSON) }
        let client = SanctuarySyncClient(transport: stub)
        let export = try await client.exportProfile(profileId: 1)
        XCTAssertEqual(export.schemaVersion, "glowpond.sanctuary.v1")
        XCTAssertEqual(export.profile.displayName, "Natalia")
        XCTAssertEqual(export.profile.comfort?.theme, .paper)
        XCTAssertEqual(export.profile.comfort?.textDensity, .spacious)
        XCTAssertEqual(export.sessions.first?.calmMs, 120_000)
        XCTAssertEqual(export.sessions.first?.scene, .dawn)
        XCTAssertEqual(export.reflections.first?.moodTag, "grateful")
        XCTAssertEqual(export.soundPresets.first?.isDefault, true)
        XCTAssertEqual(stub.requests.first?.url.path, "/api/v1/profiles/1/export")
    }

    func testRecordCalmSendsSnakeCaseBody() async throws {
        let stub = StubTransport { _ in jsonResponse(200, sessionJSON) }
        let client = SanctuarySyncClient(baseURL: URL(string: "http://localhost:8090/")!, transport: stub)
        let session = try await client.recordCalm(
            profileId: 1,
            RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 60_000, intentionText: "Slow down", targetMinutes: 5, scene: .dawn)
        )
        XCTAssertEqual(session.lotusStage, "Unfurling")
        let request = try XCTUnwrap(stub.requests.first)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.absoluteString, "http://localhost:8090/api/v1/profiles/1/sessions")
        XCTAssertEqual(request.headers["Content-Type"], "application/json")
        let body = bodyJSON(request)
        XCTAssertEqual(body["session_day"] as? String, "2026-12-26")
        XCTAssertEqual(body["calm_ms_delta"] as? Int, 60_000)
        XCTAssertEqual(body["intention_text"] as? String, "Slow down")
        XCTAssertEqual(body["scene"] as? String, "dawn")
    }

    func testRecordCalmValidatesBeforeSending() async {
        let stub = StubTransport { _ in jsonResponse(200, sessionJSON) }
        let client = SanctuarySyncClient(transport: stub)
        do {
            try await client.recordCalm(profileId: 1, RecordCalmRequest(sessionDay: "26-12-2026", calmMsDelta: 1))
            XCTFail("expected invalid day")
        } catch let error as ServiceClientError {
            guard case .invalidRequest = error else { return XCTFail("unexpected \(error)") }
        } catch { XCTFail("unexpected \(error)") }
        do {
            try await client.recordCalm(profileId: 0, RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 1))
            XCTFail("expected invalid profile")
        } catch {}
        XCTAssertTrue(stub.requests.isEmpty)
    }

    func testSyncSendsIfNoneMatchAndHandles304() async throws {
        let stub = StubTransport { _ in HTTPResponse(statusCode: 304, headers: ["Etag": "\"abc123\""]) }
        let client = SanctuarySyncClient(transport: stub)
        let result = try await client.sync(
            profileId: 1,
            SyncRequest(deviceId: "iphone-1", platform: .ios, clientRevision: 7, knownStateHash: "abc123")
        )
        XCTAssertTrue(result.unchanged)
        XCTAssertNil(result.snapshot)
        XCTAssertEqual(result.stateHash, "abc123")
        XCTAssertEqual(result.checkpoint.clientRevision, 7)
        XCTAssertEqual(stub.requests.first?.headers["If-None-Match"], "\"abc123\"")
        let body = bodyJSON(stub.requests[0])
        XCTAssertEqual(body["device_id"] as? String, "iphone-1")
        XCTAssertEqual(body["platform"] as? String, "ios")
        XCTAssertEqual(body["client_revision"] as? Int, 7)
    }

    func testSyncDecodesChangedSnapshot() async throws {
        let payload = "{\"state_hash\":\"h1\",\"unchanged\":false,\"checkpoint\":{\"profile_id\":1,\"device_id\":\"iphone-1\",\"platform\":\"ios\",\"client_revision\":2,\"state_hash\":\"h1\",\"last_synced_at\":\"2026-12-26T10:00:00Z\"},\"snapshot\":\(exportJSON)}"
        let stub = StubTransport { _ in jsonResponse(200, payload, headers: ["ETag": "\"h1\""]) }
        let client = SanctuarySyncClient(transport: stub)
        let result = try await client.sync(profileId: 1, SyncRequest(deviceId: "iphone-1"))
        XCTAssertFalse(result.unchanged)
        XCTAssertEqual(result.stateHash, "h1")
        XCTAssertEqual(result.snapshot?.sessions.count, 1)
        XCTAssertNil(stub.requests.first?.headers["If-None-Match"])
    }

    func testServerValidationErrorSurfacesMessage() async {
        let stub = StubTransport { _ in jsonResponse(404, "{\"error\":\"Profile 9 not found\"}") }
        let client = SanctuarySyncClient(transport: stub)
        do {
            _ = try await client.profile(id: 9)
            XCTFail("expected error")
        } catch let error as ServiceClientError {
            XCTAssertEqual(error, .httpStatus(404, message: "Profile 9 not found"))
        } catch { XCTFail("unexpected \(error)") }
    }

    func testReflectionLengthValidation() async {
        let stub = StubTransport { _ in jsonResponse(201, "{}") }
        let client = SanctuarySyncClient(transport: stub)
        do {
            try await client.addReflection(profileId: 1, AddReflectionRequest(sessionDay: "2026-12-26", noteText: "   "))
            XCTFail("expected empty note rejection")
        } catch {}
        do {
            try await client.addReflection(profileId: 1, AddReflectionRequest(sessionDay: "2026-12-26", noteText: String(repeating: "a", count: 281)))
            XCTFail("expected long note rejection")
        } catch {}
        XCTAssertTrue(stub.requests.isEmpty)
    }
}
