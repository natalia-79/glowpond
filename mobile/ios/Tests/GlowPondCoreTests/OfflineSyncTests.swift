import XCTest
@testable import GlowPondCore

/// In-memory Sanctuary API stand-in that applies additive calm time like the real service.
final class FakeSanctuary: @unchecked Sendable {
    var calmByDay: [String: Int64] = [:]
    var reflections: [(String, String, String)] = []
    var comfortUpdates = 0
    var offline = false
    var failNextSessionAfterApply = false
    var rejectReflections = false
    var sessionPosts = 0

    func transport() -> StubTransport {
        StubTransport { [self] request in
            if offline { throw ServiceClientError.transport("offline") }
            let path = request.url.path
            if path.hasSuffix("/sessions") && request.method == "POST" {
                sessionPosts += 1
                let body = bodyJSON(request)
                let day = body["session_day"] as? String ?? ""
                let delta = Int64(body["calm_ms_delta"] as? Int ?? 0)
                calmByDay[day, default: 0] += delta
                if failNextSessionAfterApply {
                    failNextSessionAfterApply = false
                    throw ServiceClientError.transport("connection dropped after write")
                }
                return jsonResponse(200, sessionJSON)
            }
            if path.hasSuffix("/sessions") {
                let items = calmByDay.sorted { $0.key > $1.key }.map { day, ms in
                    "{\"id\":1,\"profile_id\":1,\"session_day\":\"\(day)\",\"intention_text\":\"\",\"target_minutes\":5,\"calm_ms\":\(ms),\"completed\":false,\"scene\":\"mist\"}"
                }
                return jsonResponse(200, "{\"sessions\":[\(items.joined(separator: ","))]}")
            }
            if path.hasSuffix("/reflections") && request.method == "POST" {
                if rejectReflections { return jsonResponse(400, "{\"error\":\"note_text cannot be empty\"}") }
                let body = bodyJSON(request)
                reflections.append((body["session_day"] as? String ?? "", body["mood_tag"] as? String ?? "calm", body["note_text"] as? String ?? ""))
                return jsonResponse(201, "{\"id\":1,\"profile_id\":1,\"session_day\":\"2026-12-26\",\"mood_tag\":\"calm\",\"note_text\":\"ok\"}")
            }
            if path.hasSuffix("/reflections") {
                let items = reflections.enumerated().map { index, note in
                    "{\"id\":\(index + 1),\"profile_id\":1,\"session_day\":\"\(note.0)\",\"mood_tag\":\"\(note.1)\",\"note_text\":\"\(note.2)\"}"
                }
                return jsonResponse(200, "{\"reflections\":[\(items.joined(separator: ","))]}")
            }
            if path.hasSuffix("/comfort") {
                comfortUpdates += 1
                return jsonResponse(200, "{\"profile_id\":1,\"motion\":\"still\",\"theme\":\"mist\",\"text_density\":\"standard\",\"reduce_motion_override\":true}")
            }
            return jsonResponse(404, "{\"error\":\"not found\"}")
        }
    }
}

final class OfflineSyncQueueTests: XCTestCase {
    func testQueueKeepsCaptureOrderAndPersists() throws {
        var queue = OfflineSyncQueue()
        queue.enqueue(profileId: 1, .recordCalm(RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 60_000)), baselineCalmMs: 0, id: "a")
        queue.enqueue(profileId: 1, .addReflection(AddReflectionRequest(sessionDay: "2026-12-26", noteText: "Quiet evening")), id: "b")
        XCTAssertEqual(queue.entries.map(\.id), ["a", "b"])
        XCTAssertEqual(queue.pendingCalmMs(profileId: 1, day: "2026-12-26"), 60_000)
        XCTAssertEqual(queue.pendingCalmMs(profileId: 2, day: "2026-12-26"), 0)

        let restored = try OfflineSyncQueue.decode(try queue.encoded())
        XCTAssertEqual(restored, queue)
        let json = String(decoding: try queue.encoded(), as: UTF8.self)
        XCTAssertTrue(json.contains("next_sequence"), json)
    }

    func testLatestComfortUpdateReplacesEarlierPendingOne() {
        var queue = OfflineSyncQueue()
        queue.enqueue(profileId: 1, .updateComfort(UpdateComfortRequest(motion: .gentle)), id: "c1")
        queue.enqueue(profileId: 1, .recordCalm(RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 1_000)), id: "s1")
        queue.enqueue(profileId: 1, .updateComfort(UpdateComfortRequest(motion: .still)), id: "c2")
        queue.enqueue(profileId: 2, .updateComfort(UpdateComfortRequest(theme: .paper)), id: "c3")
        XCTAssertEqual(queue.entries.map(\.id), ["s1", "c2", "c3"])
    }

    func testFlushDeliversInOrderAndClearsQueue() async {
        let server = FakeSanctuary()
        let client = SanctuarySyncClient(transport: server.transport())
        var queue = OfflineSyncQueue()
        queue.enqueue(profileId: 1, .recordCalm(RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 60_000)), baselineCalmMs: 0)
        queue.enqueue(profileId: 1, .recordCalm(RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 30_000)), baselineCalmMs: 60_000)
        queue.enqueue(profileId: 1, .addReflection(AddReflectionRequest(sessionDay: "2026-12-26", moodTag: .rested, noteText: "Rested")))
        queue.enqueue(profileId: 1, .updateComfort(UpdateComfortRequest(motion: .still, reduceMotionOverride: true)))

        let report = await queue.flush(using: client)
        XCTAssertEqual(report.delivered, 4)
        XCTAssertEqual(report.remaining, 0)
        XCTAssertTrue(queue.isEmpty)
        XCTAssertEqual(server.calmByDay["2026-12-26"], 90_000)
        XCTAssertEqual(server.reflections.count, 1)
        XCTAssertEqual(server.comfortUpdates, 1)
    }

    func testFlushStopsWhileOfflineAndKeepsEntries() async {
        let server = FakeSanctuary()
        server.offline = true
        let client = SanctuarySyncClient(transport: server.transport())
        var queue = OfflineSyncQueue()
        queue.enqueue(profileId: 1, .recordCalm(RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 60_000)), baselineCalmMs: 0)
        queue.enqueue(profileId: 1, .addReflection(AddReflectionRequest(sessionDay: "2026-12-26", noteText: "Later")))

        let report = await queue.flush(using: client)
        XCTAssertTrue(report.stoppedByConnectivity)
        XCTAssertEqual(report.remaining, 2)
        XCTAssertEqual(queue.entries.first?.attempts, 1)
        XCTAssertEqual(queue.entries.first?.deliveryUncertain, true)

        server.offline = false
        let second = await queue.flush(using: client)
        XCTAssertEqual(second.delivered, 2)
        XCTAssertTrue(queue.isEmpty)
    }

    func testRetryAfterUncertainDeliveryDoesNotDoubleCountCalmTime() async {
        let server = FakeSanctuary()
        server.failNextSessionAfterApply = true
        let client = SanctuarySyncClient(transport: server.transport())
        var queue = OfflineSyncQueue()
        queue.enqueue(profileId: 1, .recordCalm(RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 60_000)), baselineCalmMs: 0)

        let first = await queue.flush(using: client)
        XCTAssertTrue(first.stoppedByConnectivity)
        XCTAssertEqual(server.calmByDay["2026-12-26"], 60_000)

        let second = await queue.flush(using: client)
        XCTAssertEqual(second.skippedAsAlreadyApplied, 1)
        XCTAssertEqual(second.delivered, 0)
        XCTAssertTrue(queue.isEmpty)
        XCTAssertEqual(server.calmByDay["2026-12-26"], 60_000)
        XCTAssertEqual(server.sessionPosts, 1)
    }

    func testRejectedWritesAreDroppedAndReported() async {
        let server = FakeSanctuary()
        server.rejectReflections = true
        let client = SanctuarySyncClient(transport: server.transport())
        var queue = OfflineSyncQueue()
        queue.enqueue(profileId: 1, .addReflection(AddReflectionRequest(sessionDay: "2026-12-26", noteText: "x")), id: "bad")
        queue.enqueue(profileId: 1, .recordCalm(RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 5_000)), baselineCalmMs: 0, id: "good")

        let report = await queue.flush(using: client)
        XCTAssertEqual(report.rejected.map(\.id), ["bad"])
        XCTAssertEqual(report.delivered, 1)
        XCTAssertTrue(queue.isEmpty)
    }
}

final class SanctuaryReconcilerTests: XCTestCase {
    func export(calmMs: Int64, intention: String = "Server intention", daysVisited: Int = 4, reduceMotion: Bool = false) throws -> SanctuaryExport {
        let json = """
        {"schema_version":"glowpond.sanctuary.v1",
         "profile":{"id":1,"display_name":"Natalia","preferred_scene":"dusk","daily_target_minutes":10,"days_visited":\(daysVisited),"last_visit_day":"2026-12-25","welcomed":true,
           "comfort":{"motion":"flowing","theme":"paper","text_density":"standard","reduce_motion_override":\(reduceMotion)}},
         "sessions":[{"id":1,"profile_id":1,"session_day":"2026-12-26","intention_text":"\(intention)","target_minutes":5,"calm_ms":\(calmMs),"completed":false,"scene":"dawn"}],
         "reflections":[],"sound_presets":[]}
        """
        return try ServiceCoding.decode(SanctuaryExport.self, from: Data(json.utf8))
    }

    func testServerCalmTimeWinsWhenAheadAndNeverGoesBackwards() throws {
        let local = LotusGoal(intention: "Local", target: 5, day: "2026-12-26", todayMs: 60_000, daysVisited: 2)
        let ahead = SanctuaryReconciler.reconcile(local: local, localComfort: ComfortSettings(), remote: try export(calmMs: 180_000), day: "2026-12-26")
        XCTAssertEqual(ahead.lotus.todayMs, 180_000)
        XCTAssertTrue(ahead.calmTimeMergedFromServer)
        XCTAssertEqual(ahead.lotus.stage, .blooming)
        XCTAssertEqual(ahead.lotus.daysVisited, 4)
        XCTAssertEqual(ahead.lotus.scene, .dawn)
        XCTAssertEqual(ahead.intentionSource, .server)

        let behind = SanctuaryReconciler.reconcile(local: local, localComfort: ComfortSettings(), remote: try export(calmMs: 10_000), day: "2026-12-26")
        XCTAssertEqual(behind.lotus.todayMs, 60_000)
        XCTAssertFalse(behind.calmTimeMergedFromServer)
        XCTAssertEqual(behind.lotus.daysVisited, 4)
    }

    func testPendingOfflineCalmIsAddedToServerValue() throws {
        var queue = OfflineSyncQueue()
        queue.enqueue(profileId: 1, .recordCalm(RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 120_000, intentionText: "Local edit")), baselineCalmMs: 60_000)
        let local = LotusGoal(intention: "Local edit", target: 5, day: "2026-12-26", todayMs: 60_000)
        let outcome = SanctuaryReconciler.reconcile(local: local, localComfort: ComfortSettings(), remote: try export(calmMs: 60_000), pending: queue, day: "2026-12-26")
        XCTAssertEqual(outcome.lotus.todayMs, 180_000)
        XCTAssertEqual(outcome.lotus.intention, "Local edit")
        XCTAssertEqual(outcome.intentionSource, .local)
    }

    func testCompletionAndComfortRules() throws {
        let local = LotusGoal(target: 5, day: "2026-12-26", todayMs: 0)
        let done = SanctuaryReconciler.reconcile(local: local, localComfort: ComfortSettings(), remote: try export(calmMs: 300_000, reduceMotion: true), day: "2026-12-26")
        XCTAssertEqual(done.lotus.completedDay, "2026-12-26")
        XCTAssertEqual(done.comfort.theme, .paper)
        XCTAssertEqual(done.comfort.motion, .still)
        XCTAssertEqual(done.comfortSource, .server)

        var queue = OfflineSyncQueue()
        queue.enqueue(profileId: 1, .updateComfort(UpdateComfortRequest(theme: .contrast)))
        let pending = SanctuaryReconciler.reconcile(local: local, localComfort: ComfortSettings(theme: .contrast), remote: try export(calmMs: 0), pending: queue, day: "2026-12-26")
        XCTAssertEqual(pending.comfort.theme, .contrast)
        XCTAssertEqual(pending.comfortSource, .localPending)

        let store = SanctuaryStore(currentDay: "2026-12-26")
        store.setSoundsEnabled(true)
        store.restoreReconciled(lotus: done.lotus, comfort: done.comfort)
        XCTAssertEqual(store.lotus.todayMs, 300_000)
        XCTAssertFalse(store.soundsEnabled)
    }

    func testNewDayIgnoresPreviousLocalCalm() throws {
        let local = LotusGoal(target: 5, day: "2026-12-25", todayMs: 240_000, daysVisited: 9)
        let outcome = SanctuaryReconciler.reconcile(local: local, localComfort: ComfortSettings(), remote: try export(calmMs: 30_000, daysVisited: 3), day: "2026-12-26")
        XCTAssertEqual(outcome.lotus.day, "2026-12-26")
        XCTAssertEqual(outcome.lotus.todayMs, 30_000)
        XCTAssertEqual(outcome.lotus.daysVisited, 9)
    }
}
