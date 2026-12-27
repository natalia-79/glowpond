import XCTest
@testable import GlowPondCore

final class BreathCadenceEngineTests: XCTestCase {
    func testLotusPresetMatchesRitualStreamPhases() {
        let engine = BreathCadenceEngine(preset: BreathPreset.builtIn[0])
        XCTAssertEqual(engine.cycleDurationSeconds, 14)
        XCTAssertEqual(engine.plannedSeconds, 56)
        let expected: [(Int, CadencePhase, Int)] = [
            (0, .inhale, 1), (3, .inhale, 1), (4, .hold, 1), (7, .hold, 1),
            (8, .exhale, 1), (13, .exhale, 1), (14, .inhale, 2),
        ]
        for (elapsed, phase, cycle) in expected {
            let window = engine.window(atElapsedSeconds: elapsed)
            XCTAssertEqual(window.phase, phase, "elapsed \(elapsed)")
            XCTAssertEqual(window.cycle, cycle, "elapsed \(elapsed)")
            XCTAssertFalse(window.complete)
        }
        XCTAssertEqual(engine.window(atElapsedSeconds: 4).phaseRemainingSeconds, 4)
        XCTAssertTrue(engine.window(atElapsedSeconds: 56).complete)
        XCTAssertNil(engine.window(atElapsedSeconds: 56).phase)
    }

    func testSoftRippleSkipsZeroHold() {
        let engine = BreathCadenceEngine(preset: BreathPreset.builtIn[3], cycles: 2)
        XCTAssertEqual(engine.cycleDurationSeconds, 10)
        XCTAssertEqual(engine.window(atElapsedSeconds: 4).phase, .inhale)
        XCTAssertEqual(engine.window(atElapsedSeconds: 5).phase, .exhale)
        let second = engine.window(atElapsedSeconds: 10)
        XCTAssertEqual(second.phase, .inhale)
        XCTAssertEqual(second.cycle, 2)
        XCTAssertEqual(engine.completedCycles(atElapsedSeconds: 10), 1)
        XCTAssertEqual(engine.completedCycles(atElapsedSeconds: 25), 2)
    }

    func testBoxBreathIncludesRest() {
        let engine = BreathCadenceEngine(preset: BreathPreset.builtIn[1], cycles: 1)
        let rest = engine.window(atElapsedSeconds: 12)
        XCTAssertEqual(rest.phase, .rest)
        XCTAssertEqual(rest.phaseRemainingSeconds, 4)
        XCTAssertEqual(engine.cycleDurationSeconds, 16)
    }

    func testOpennessFollowsPhase() {
        let engine = BreathCadenceEngine(preset: BreathPreset.builtIn[0])
        XCTAssertEqual(engine.openness(atElapsedSeconds: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(engine.openness(atElapsedSeconds: 2), 0.5, accuracy: 0.0001)
        XCTAssertEqual(engine.openness(atElapsedSeconds: 5), 1, accuracy: 0.0001)
        XCTAssertEqual(engine.openness(atElapsedSeconds: 11), 0.5, accuracy: 0.0001)
        XCTAssertEqual(engine.openness(atElapsedSeconds: 60), 0, accuracy: 0.0001)
    }

    func testSessionClockPausesAndResumes() {
        var clock = BreathSessionClock(engine: BreathCadenceEngine(preset: BreathPreset.builtIn[0]))
        XCTAssertEqual(clock.elapsed(at: 100), 0)
        clock.start(at: 100)
        XCTAssertEqual(clock.elapsed(at: 104), 4)
        XCTAssertEqual(clock.window(at: 104).phase, .hold)
        clock.pause(at: 105)
        XCTAssertEqual(clock.elapsed(at: 200), 5)
        clock.resume(at: 200)
        XCTAssertEqual(clock.elapsed(at: 203), 8)
        XCTAssertEqual(clock.window(at: 203).phase, .exhale)
        XCTAssertFalse(clock.isComplete(at: 203))
        XCTAssertTrue(clock.isComplete(at: 251))
    }

    func testBuiltInPresetsAreValid() {
        XCTAssertEqual(BreathPreset.builtIn.count, 4)
        XCTAssertTrue(BreathPreset.builtIn.allSatisfy(\.isValid))
        XCTAssertFalse(BreathPreset(slug: "x", name: "X", inhaleSeconds: 0, exhaleSeconds: 4).isValid)
    }
}

final class RitualScheduleEvaluatorTests: XCTestCase {
    func utc(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int = 0) -> Date {
        var c = DateComponents()
        c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi; c.second = s
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: c)!
    }

    func testOvernightQuietHours() throws {
        let got = try RitualScheduleEvaluator.evaluate(
            at: utc(2026, 12, 26, 3, 0), timezone: "UTC",
            quietHoursStart: "22:00", quietHoursEnd: "07:00", ritualTime: "08:00", enabled: true)
        XCTAssertTrue(got.inQuietHours)
        XCTAssertFalse(got.shouldNotify)
        XCTAssertEqual(got.nextWindowUtc, "2026-12-26T08:00:00Z")
    }

    func testQuietHoursBoundaries() throws {
        let start = try RitualScheduleEvaluator.evaluate(
            at: utc(2026, 12, 26, 22, 0), quietHoursStart: "22:00", quietHoursEnd: "07:00")
        XCTAssertTrue(start.inQuietHours)
        XCTAssertEqual(start.nextWindowUtc, "2026-12-27T07:00:00Z")

        let end = try RitualScheduleEvaluator.evaluate(
            at: utc(2026, 12, 26, 7, 0), quietHoursStart: "22:00", quietHoursEnd: "07:00")
        XCTAssertFalse(end.inQuietHours)
        XCTAssertTrue(end.shouldNotify)
    }

    func testRitualInsideQuietHoursDefersToQuietEnd() throws {
        let late = try RitualScheduleEvaluator.evaluate(
            at: utc(2026, 12, 26, 23, 30), quietHoursStart: "22:00", quietHoursEnd: "07:00", ritualTime: "23:00")
        XCTAssertFalse(late.shouldNotify)
        XCTAssertTrue(late.inQuietHours)
        XCTAssertEqual(late.nextWindowUtc, "2026-12-27T07:00:00Z")

        let morning = try RitualScheduleEvaluator.evaluate(
            at: utc(2026, 12, 27, 7, 0), quietHoursStart: "22:00", quietHoursEnd: "07:00", ritualTime: "23:00")
        XCTAssertTrue(morning.shouldNotify)
        XCTAssertFalse(morning.inQuietHours)
    }

    func testTimezoneEvaluation() throws {
        let got = try RitualScheduleEvaluator.evaluate(
            at: utc(2026, 12, 26, 2, 0), timezone: "America/Port_of_Spain",
            quietHoursStart: "22:00", quietHoursEnd: "07:00", ritualTime: "22:00")
        XCTAssertEqual(got.localTime, "22:00")
        XCTAssertTrue(got.inQuietHours)
        XCTAssertFalse(got.shouldNotify)
    }

    func testRitualMinuteNotifies() throws {
        let at = try RitualScheduleEvaluator.evaluate(
            at: utc(2026, 12, 26, 8, 0, 30), quietHoursStart: "22:00", quietHoursEnd: "07:00", ritualTime: "08:00")
        XCTAssertTrue(at.shouldNotify)
        XCTAssertEqual(at.nextWindowUtc, "2026-12-26T08:00:00Z")

        let later = try RitualScheduleEvaluator.evaluate(
            at: utc(2026, 12, 26, 8, 1), quietHoursStart: "22:00", quietHoursEnd: "07:00", ritualTime: "08:00")
        XCTAssertFalse(later.shouldNotify)
        XCTAssertEqual(later.nextWindowUtc, "2026-12-27T08:00:00Z")
    }

    func testDisabledAndSameDayQuietHours() throws {
        let disabled = try RitualScheduleEvaluator.evaluate(at: utc(2026, 12, 26, 8, 0), ritualTime: "08:00", enabled: false)
        XCTAssertFalse(disabled.shouldNotify)

        let afternoon = try RitualScheduleEvaluator.evaluate(
            at: utc(2026, 12, 26, 14, 0), quietHoursStart: "13:00", quietHoursEnd: "15:00", ritualTime: "14:00")
        XCTAssertTrue(afternoon.inQuietHours)
        XCTAssertFalse(afternoon.shouldNotify)
        XCTAssertEqual(afternoon.nextWindowUtc, "2026-12-26T15:00:00Z")
    }

    func testInvalidScheduleInputs() {
        XCTAssertThrowsError(try RitualScheduleEvaluator.evaluate(timezone: "Not/AZone")) {
            XCTAssertEqual($0 as? RitualScheduleError, .unknownTimezone("Not/AZone"))
        }
        XCTAssertThrowsError(try RitualScheduleEvaluator.evaluate(quietHoursStart: "22:00")) {
            XCTAssertEqual($0 as? RitualScheduleError, .unpairedQuietHours)
        }
        XCTAssertThrowsError(try RitualScheduleEvaluator.evaluate(ritualTime: "25:00"))
        XCTAssertThrowsError(try RitualScheduleEvaluator.evaluate(ritualTime: "8:00"))
        XCTAssertThrowsError(try RitualScheduleEvaluator.evaluate(ritualTime: "08:0a"))
    }
}

final class SSEParserTests: XCTestCase {
    let stream = """
    event: phase
    data: {"session_id":"s1","preset":"lotus-4-4-6","phase":"inhale","cycle":1,"cycles":4,"phase_elapsed_seconds":0,"phase_remaining_seconds":4,"phase_duration_seconds":4,"elapsed_seconds":0,"complete":false}

    : keep-alive comment

    event: phase
    data: {"session_id":"s1","preset":"lotus-4-4-6","phase":"hold","cycle":1,"cycles":4,"phase_elapsed_seconds":0,"phase_remaining_seconds":4,"phase_duration_seconds":4,"elapsed_seconds":4,"complete":false}

    event: complete
    data: {"session_id":"s1","preset":"lotus-4-4-6","status":"completed","mindful_seconds":56,"cycles":4}


    """

    func testParsesPhaseAndCompleteEvents() throws {
        let events = try SSEParser.parse(stream).map(RitualStreamEvent.decode)
        XCTAssertEqual(events.count, 3)
        guard case .phase(let first) = events[0], case .phase(let second) = events[1], case .complete(let done) = events[2] else {
            return XCTFail("unexpected events \(events)")
        }
        XCTAssertEqual(first.window.phase, .inhale)
        XCTAssertEqual(first.sessionId, "s1")
        XCTAssertEqual(second.window.phase, .hold)
        XCTAssertEqual(second.window.elapsedSeconds, 4)
        XCTAssertEqual(done.mindfulSeconds, 56)
        XCTAssertEqual(done.status, "completed")
    }

    func testIncrementalChunksAndCRLF() throws {
        var parser = SSEParser()
        XCTAssertTrue(parser.feed("event: phase\r\ndata: {\"a\"").isEmpty)
        XCTAssertTrue(parser.feed(":1}\r").isEmpty)
        let events = parser.feed("\n\r\n")
        XCTAssertEqual(events, [ServerSentEvent(event: "phase", data: "{\"a\":1}")])
    }

    func testMultiLineDataAndCompletedPhaseWindow() throws {
        let events = SSEParser.parse("data: line1\ndata: line2\n\n")
        XCTAssertEqual(events.first?.data, "line1\nline2")
        XCTAssertEqual(events.first?.event, "message")

        let complete = "event: phase\ndata: {\"session_id\":\"s\",\"preset\":\"p\",\"phase\":\"\",\"cycle\":4,\"cycles\":4,\"elapsed_seconds\":56,\"complete\":true}\n\n"
        guard case .phase(let phase)? = try SSEParser.parse(complete).map(RitualStreamEvent.decode).first else {
            return XCTFail("expected phase")
        }
        XCTAssertNil(phase.window.phase)
        XCTAssertTrue(phase.window.complete)
    }

    func testRitualStreamClientCollectsBoundedStream() async throws {
        let stub = StubTransport { _ in HTTPResponse(statusCode: 200, headers: ["Content-Type": "text/event-stream"], body: Data(self.stream.utf8)) }
        let client = RitualStreamClient(transport: stub)
        let events = try await client.collectStream(sessionId: "s1", maxEvents: 2)
        XCTAssertEqual(events.count, 3)
        XCTAssertEqual(stub.requests.first?.url.query, "max_events=2")
        XCTAssertEqual(stub.requests.first?.url.path, "/api/v1/sessions/s1/stream")
    }

    func testRitualStreamClientDecodesPresets() async throws {
        let json = """
        {"presets":[{"slug":"lotus-4-4-6","name":"Lotus Breath","inhale_seconds":4,"hold_seconds":4,"exhale_seconds":6,"rest_seconds":0,"cycles":4,"description":"Lotus","default":true,"cycle_seconds":14,"total_seconds":56}]}
        """
        let stub = StubTransport { request in
            if request.url.path == "/api/v1/sessions" {
                return jsonResponse(201, "{\"id\":\"s1\",\"preset\":\"lotus-4-4-6\",\"status\":\"active\",\"cycles\":4,\"cycle_seconds\":14,\"planned_seconds\":56,\"mindful_seconds\":0,\"started_at\":\"2026-12-26T12:00:00Z\"}")
            }
            return jsonResponse(200, json)
        }
        let client = RitualStreamClient(transport: stub)
        let presets = try await client.presets()
        XCTAssertEqual(presets.first?.isDefault, true)
        XCTAssertEqual(presets.first?.cycleSeconds, 14)
        let session = try await client.startSession(preset: "lotus-4-4-6", cycles: 4)
        XCTAssertEqual(session.id, "s1")
        XCTAssertNil(session.completedAt)
        XCTAssertEqual(bodyJSON(stub.requests[1])["cycles"] as? Int, 4)
        do {
            _ = try await client.startSession(preset: "lotus-4-4-6", cycles: 31)
            XCTFail("expected cycles validation")
        } catch {}
    }
}
