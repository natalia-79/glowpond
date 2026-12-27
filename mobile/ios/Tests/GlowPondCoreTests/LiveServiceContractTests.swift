import XCTest
@testable import GlowPondCore

/// Live contract checks against locally running services.
/// Enabled only when GLOWPOND_LIVE_SANCTUARY_URL and GLOWPOND_LIVE_RITUAL_URL are set.
final class LiveServiceContractTests: XCTestCase {
    func liveURLs() throws -> (URL, URL) {
        let env = ProcessInfo.processInfo.environment
        guard let sanctuary = env["GLOWPOND_LIVE_SANCTUARY_URL"].flatMap(URL.init(string:)),
              let ritual = env["GLOWPOND_LIVE_RITUAL_URL"].flatMap(URL.init(string:)) else {
            throw XCTSkip("Live service URLs not configured")
        }
        return (sanctuary, ritual)
    }

    func testSanctuaryAPIContract() async throws {
        let (sanctuaryURL, _) = try liveURLs()
        let client = SanctuarySyncClient(baseURL: sanctuaryURL)
        let healthy = try await client.isHealthy()
        XCTAssertTrue(healthy)

        let profile = try await client.profile(id: 1)
        XCTAssertEqual(profile.id, 1)
        XCTAssertNotNil(profile.comfort)

        let before = try await client.sessions(profileId: 1, limit: 90).first { $0.sessionDay == "2026-12-26" }?.calmMs ?? 0
        let recorded = try await client.recordCalm(
            profileId: 1,
            RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 60_000, intentionText: "Evening lotus", targetMinutes: 5, scene: .moonlit)
        )
        XCTAssertEqual(recorded.calmMs, before + 60_000)
        XCTAssertEqual(recorded.scene, .moonlit)

        let note = try await client.addReflection(
            profileId: 1,
            AddReflectionRequest(sessionDay: "2026-12-26", moodTag: .grounded, noteText: "Listened to the rain")
        )
        XCTAssertEqual(note.moodTag, "grounded")
        let notes = try await client.reflections(profileId: 1)
        XCTAssertTrue(notes.contains { $0.id == note.id })

        let comfort = try await client.updateComfort(profileId: 1, UpdateComfortRequest(theme: .paper, textDensity: .spacious))
        XCTAssertEqual(comfort.theme, .paper)
        XCTAssertEqual(comfort.textDensity, .spacious)

        let first = try await client.sync(profileId: 1, SyncRequest(deviceId: "swift-live", platform: .ios, clientRevision: 1))
        XCTAssertFalse(first.unchanged)
        let snapshot = try XCTUnwrap(first.snapshot)
        XCTAssertEqual(snapshot.profile.comfort?.theme, .paper)
        XCTAssertEqual(first.stateHash.count, 64)

        let second = try await client.sync(
            profileId: 1,
            SyncRequest(deviceId: "swift-live", platform: .ios, clientRevision: 2, knownStateHash: first.stateHash)
        )
        XCTAssertTrue(second.unchanged)
        XCTAssertEqual(second.stateHash, first.stateHash)

        let export = try await client.exportProfile(profileId: 1)
        let outcome = SanctuaryReconciler.reconcile(
            local: LotusGoal(day: "2026-12-26"),
            localComfort: ComfortSettings(),
            remote: export,
            day: "2026-12-26"
        )
        XCTAssertEqual(outcome.lotus.todayMs, before + 60_000)
        XCTAssertEqual(outcome.comfort.theme, .paper)

        // Offline queue replay against the live service.
        var queue = OfflineSyncQueue()
        queue.enqueue(profileId: 1, .recordCalm(RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: 30_000)), baselineCalmMs: before + 60_000)
        let report = await queue.flush(using: client)
        XCTAssertEqual(report.delivered, 1)
        let after = try await client.sessions(profileId: 1, limit: 90).first { $0.sessionDay == "2026-12-26" }?.calmMs
        XCTAssertEqual(after, before + 90_000)

        do {
            _ = try await client.profile(id: 999_999)
            XCTFail("expected 404")
        } catch let error as ServiceClientError {
            guard case .httpStatus(404, _) = error else { return XCTFail("unexpected \(error)") }
        }
    }

    func testRitualStreamContract() async throws {
        let (_, ritualURL) = try liveURLs()
        let client = RitualStreamClient(baseURL: ritualURL)
        let presets = try await client.presets()
        XCTAssertEqual(presets.map(\.slug), BreathPreset.builtIn.map(\.slug))
        for preset in presets {
            let local = try XCTUnwrap(BreathPreset.builtIn.first { $0.slug == preset.slug })
            XCTAssertEqual(preset.cycleSeconds, local.cycleDurationSeconds)
        }

        let session = try await client.startSession(preset: "box-4-4-4-4", cycles: 1)
        XCTAssertEqual(session.status, "active")
        XCTAssertEqual(session.plannedSeconds, 16)
        let events = try await client.collectStream(sessionId: session.id, maxEvents: 3)
        XCTAssertEqual(events.count, 3)
        let engine = BreathCadenceEngine(preset: presets.first { $0.slug == "box-4-4-4-4" }!, cycles: 1)
        for event in events {
            guard case .phase(let phase) = event else { return XCTFail("expected phase event") }
            XCTAssertEqual(phase.window, engine.window(atElapsedSeconds: phase.window.elapsedSeconds))
        }
        let fetched = try await client.session(id: session.id)
        XCTAssertEqual(fetched.id, session.id)
        let completed = try await client.completeSession(id: session.id)
        XCTAssertEqual(completed.status, "completed")

        let remote = try await client.evaluateSchedule(
            ScheduleEvaluationRequest(at: "2026-12-26T23:30:00Z", timezone: "UTC", quietHoursStart: "22:00", quietHoursEnd: "07:00", ritualTime: "23:00", enabled: true)
        )
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let at = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 23, minute: 30))!
        let local = try RitualScheduleEvaluator.evaluate(
            at: at, timezone: "UTC", quietHoursStart: "22:00", quietHoursEnd: "07:00", ritualTime: "23:00", enabled: true
        )
        XCTAssertEqual(remote, local)
        XCTAssertEqual(remote.nextWindowUtc, "2026-12-27T07:00:00Z")

        let portOfSpain = try await client.evaluateSchedule(
            ScheduleEvaluationRequest(at: "2026-12-26T02:00:00Z", timezone: "America/Port_of_Spain", quietHoursStart: "22:00", quietHoursEnd: "07:00", ritualTime: "08:00", enabled: true)
        )
        let at2 = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 2, minute: 0))!
        XCTAssertEqual(portOfSpain, try RitualScheduleEvaluator.evaluate(
            at: at2, timezone: "America/Port_of_Spain", quietHoursStart: "22:00", quietHoursEnd: "07:00", ritualTime: "08:00", enabled: true
        ))
    }
}
