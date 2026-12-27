package com.glowpond.core

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.time.Instant
import java.time.ZoneOffset
import java.time.ZonedDateTime

class BreathCadenceEngineTest {
    @Test
    fun lotusPresetMatchesRitualStreamPhases() {
        val engine = BreathCadenceEngine.of(BreathPreset.builtIn[0])
        assertEquals(14, engine.cycleDurationSeconds)
        assertEquals(56, engine.plannedSeconds)
        val expected = listOf(
            Triple(0, CadencePhase.INHALE, 1), Triple(3, CadencePhase.INHALE, 1), Triple(4, CadencePhase.HOLD, 1), Triple(7, CadencePhase.HOLD, 1),
            Triple(8, CadencePhase.EXHALE, 1), Triple(13, CadencePhase.EXHALE, 1), Triple(14, CadencePhase.INHALE, 2),
        )
        for ((elapsed, phase, cycle) in expected) {
            val window = engine.window(elapsed)
            assertEquals(phase, window.phase, "elapsed $elapsed")
            assertEquals(cycle, window.cycle, "elapsed $elapsed")
            assertFalse(window.complete)
        }
        assertEquals(4, engine.window(4).phaseRemainingSeconds)
        assertTrue(engine.window(56).complete)
        assertNull(engine.window(56).phase)
    }

    @Test
    fun softRippleSkipsZeroHold() {
        val engine = BreathCadenceEngine.of(BreathPreset.builtIn[3], cycles = 2)
        assertEquals(10, engine.cycleDurationSeconds)
        assertEquals(CadencePhase.INHALE, engine.window(4).phase)
        assertEquals(CadencePhase.EXHALE, engine.window(5).phase)
        val second = engine.window(10)
        assertEquals(CadencePhase.INHALE, second.phase)
        assertEquals(2, second.cycle)
        assertEquals(1, engine.completedCycles(10))
        assertEquals(2, engine.completedCycles(25))
    }

    @Test
    fun boxBreathIncludesRest() {
        val engine = BreathCadenceEngine.of(BreathPreset.builtIn[1], cycles = 1)
        val rest = engine.window(12)
        assertEquals(CadencePhase.REST, rest.phase)
        assertEquals(4, rest.phaseRemainingSeconds)
        assertEquals(16, engine.cycleDurationSeconds)
    }

    @Test
    fun opennessFollowsPhase() {
        val engine = BreathCadenceEngine.of(BreathPreset.builtIn[0])
        assertEquals(0.0, engine.openness(0.0), 0.0001)
        assertEquals(0.5, engine.openness(2.0), 0.0001)
        assertEquals(1.0, engine.openness(5.0), 0.0001)
        assertEquals(0.5, engine.openness(11.0), 0.0001)
        assertEquals(0.0, engine.openness(60.0), 0.0001)
    }

    @Test
    fun sessionClockPausesAndResumes() {
        val clock = BreathSessionClock(BreathCadenceEngine.of(BreathPreset.builtIn[0]))
        assertEquals(0.0, clock.elapsed(100.0))
        clock.start(100.0)
        assertEquals(4.0, clock.elapsed(104.0))
        assertEquals(CadencePhase.HOLD, clock.window(104.0).phase)
        clock.pause(105.0)
        assertEquals(5.0, clock.elapsed(200.0))
        clock.resume(200.0)
        assertEquals(8.0, clock.elapsed(203.0))
        assertEquals(CadencePhase.EXHALE, clock.window(203.0).phase)
        assertFalse(clock.isComplete(203.0))
        assertTrue(clock.isComplete(251.0))
    }

    @Test
    fun builtInPresetsAreValid() {
        assertEquals(4, BreathPreset.builtIn.size)
        assertTrue(BreathPreset.builtIn.all { it.isValid })
        assertFalse(BreathPreset(slug = "x", name = "X", inhaleSeconds = 0, exhaleSeconds = 4).isValid)
    }
}

class RitualScheduleEvaluatorTest {
    private fun utc(y: Int, mo: Int, d: Int, h: Int, mi: Int, s: Int = 0): Instant =
        ZonedDateTime.of(y, mo, d, h, mi, s, 0, ZoneOffset.UTC).toInstant()

    @Test
    fun overnightQuietHours() {
        val got = RitualScheduleEvaluator.evaluate(
            at = utc(2026, 12, 26, 3, 0), timezone = "UTC",
            quietHoursStart = "22:00", quietHoursEnd = "07:00", ritualTime = "08:00", enabled = true,
        )
        assertTrue(got.inQuietHours)
        assertFalse(got.shouldNotify)
        assertEquals("2026-12-26T08:00:00Z", got.nextWindowUtc)
    }

    @Test
    fun quietHoursBoundaries() {
        val start = RitualScheduleEvaluator.evaluate(at = utc(2026, 12, 26, 22, 0), quietHoursStart = "22:00", quietHoursEnd = "07:00")
        assertTrue(start.inQuietHours)
        assertEquals("2026-12-27T07:00:00Z", start.nextWindowUtc)

        val end = RitualScheduleEvaluator.evaluate(at = utc(2026, 12, 26, 7, 0), quietHoursStart = "22:00", quietHoursEnd = "07:00")
        assertFalse(end.inQuietHours)
        assertTrue(end.shouldNotify)
    }

    @Test
    fun ritualInsideQuietHoursDefersToQuietEnd() {
        val late = RitualScheduleEvaluator.evaluate(
            at = utc(2026, 12, 26, 23, 30), quietHoursStart = "22:00", quietHoursEnd = "07:00", ritualTime = "23:00",
        )
        assertFalse(late.shouldNotify)
        assertTrue(late.inQuietHours)
        assertEquals("2026-12-27T07:00:00Z", late.nextWindowUtc)

        val morning = RitualScheduleEvaluator.evaluate(
            at = utc(2026, 12, 27, 7, 0), quietHoursStart = "22:00", quietHoursEnd = "07:00", ritualTime = "23:00",
        )
        assertTrue(morning.shouldNotify)
        assertFalse(morning.inQuietHours)
    }

    @Test
    fun timezoneEvaluation() {
        val got = RitualScheduleEvaluator.evaluate(
            at = utc(2026, 12, 26, 2, 0), timezone = "America/Port_of_Spain",
            quietHoursStart = "22:00", quietHoursEnd = "07:00", ritualTime = "22:00",
        )
        assertEquals("22:00", got.localTime)
        assertTrue(got.inQuietHours)
        assertFalse(got.shouldNotify)
    }

    @Test
    fun ritualMinuteNotifies() {
        val at = RitualScheduleEvaluator.evaluate(
            at = utc(2026, 12, 26, 8, 0, 30), quietHoursStart = "22:00", quietHoursEnd = "07:00", ritualTime = "08:00",
        )
        assertTrue(at.shouldNotify)
        assertEquals("2026-12-26T08:00:00Z", at.nextWindowUtc)
    }

    @Test
    fun disabledScheduleNeverNotifies() {
        val got = RitualScheduleEvaluator.evaluate(at = utc(2026, 12, 26, 12, 0), enabled = false)
        assertFalse(got.shouldNotify)
        assertFalse(got.enabled)
    }

    @Test
    fun invalidInputsAreRejected() {
        assertThrows(RitualScheduleException.InvalidTime::class.java) { RitualScheduleEvaluator.evaluate(ritualTime = "25:00") }
        assertThrows(RitualScheduleException.InvalidTime::class.java) { RitualScheduleEvaluator.evaluate(ritualTime = "8:00") }
        assertThrows(RitualScheduleException.InvalidTime::class.java) { RitualScheduleEvaluator.evaluate(ritualTime = "08:0a") }
        assertThrows(RitualScheduleException.UnpairedQuietHours::class.java) { RitualScheduleEvaluator.evaluate(quietHoursStart = "22:00") }
        assertThrows(RitualScheduleException.UnknownTimezone::class.java) { RitualScheduleEvaluator.evaluate(timezone = "Mars/Base") }
    }
}

class SSEParserTest {
    private val stream = """
    event: phase
    data: {"session_id":"s1","preset":"lotus-4-4-6","phase":"inhale","cycle":1,"cycles":4,"phase_elapsed_seconds":0,"phase_remaining_seconds":4,"phase_duration_seconds":4,"elapsed_seconds":0,"complete":false}

    : keep-alive comment

    event: phase
    data: {"session_id":"s1","preset":"lotus-4-4-6","phase":"hold","cycle":1,"cycles":4,"phase_elapsed_seconds":0,"phase_remaining_seconds":4,"phase_duration_seconds":4,"elapsed_seconds":4,"complete":false}

    event: complete
    data: {"session_id":"s1","preset":"lotus-4-4-6","status":"completed","mindful_seconds":56,"cycles":4}


    """.trimIndent()

    @Test
    fun parsesPhaseAndCompleteEvents() {
        val events = SSEParser.parse(stream).map(RitualStreamEvent::decode)
        assertEquals(3, events.size)
        val first = events[0] as RitualStreamEvent.Phase
        val second = events[1] as RitualStreamEvent.Phase
        val done = events[2] as RitualStreamEvent.Complete
        assertEquals(CadencePhase.INHALE, first.event.window.phase)
        assertEquals("s1", first.event.sessionId)
        assertEquals(CadencePhase.HOLD, second.event.window.phase)
        assertEquals(4, second.event.window.elapsedSeconds)
        assertEquals(56, done.event.mindfulSeconds)
        assertEquals("completed", done.event.status)
    }

    @Test
    fun incrementalChunksAndCRLF() {
        val parser = SSEParser()
        assertTrue(parser.feed("event: phase\r\ndata: {\"a\"").isEmpty())
        assertTrue(parser.feed(":1}\r").isEmpty())
        val events = parser.feed("\n\r\n")
        assertEquals(listOf(ServerSentEvent(event = "phase", data = "{\"a\":1}")), events)
    }

    @Test
    fun multiLineDataAndCompletedPhaseWindow() {
        val events = SSEParser.parse("data: line1\ndata: line2\n\n")
        assertEquals("line1\nline2", events.first().data)
        assertEquals("message", events.first().event)

        val complete = "event: phase\ndata: {\"session_id\":\"s\",\"preset\":\"p\",\"phase\":\"\",\"cycle\":4,\"cycles\":4,\"elapsed_seconds\":56,\"complete\":true}\n\n"
        val phase = SSEParser.parse(complete).map(RitualStreamEvent::decode).first() as RitualStreamEvent.Phase
        assertNull(phase.event.window.phase)
        assertTrue(phase.event.window.complete)
    }

    @Test
    fun eventIdsPersistAndUnknownEventsArePreserved() {
        val events = SSEParser.parse("id: 7\ndata: one\n\ndata: two\n\nevent: heartbeat\ndata: {}\n\n")
        assertEquals("7", events[0].id)
        assertEquals("7", events[1].id)
        val decoded = RitualStreamEvent.decode(events[2]) as RitualStreamEvent.Unknown
        assertEquals("heartbeat", decoded.event.event)
    }

    @Test
    fun ritualStreamClientCollectsBoundedStream() {
        val stub = StubTransport { HTTPResponse(200, mapOf("Content-Type" to "text/event-stream"), stream) }
        val events = RitualStreamClient(transport = stub).collectStream("s1", maxEvents = 2)
        assertEquals(3, events.size)
        assertEquals("max_events=2", stub.requests.first().url.query)
        assertEquals("/api/v1/sessions/s1/stream", stub.requests.first().url.path)
        assertEquals("text/event-stream", stub.requests.first().headers["Accept"])
    }

    @Test
    fun ritualStreamClientDecodesPresetsAndSessions() {
        val json = """
        {"presets":[{"slug":"lotus-4-4-6","name":"Lotus Breath","inhale_seconds":4,"hold_seconds":4,"exhale_seconds":6,"rest_seconds":0,"cycles":4,"description":"Lotus","default":true,"cycle_seconds":14,"total_seconds":56}]}
        """
        val stub = StubTransport { request ->
            if (request.url.path == "/api/v1/sessions") {
                jsonResponse(201, """{"id":"s1","preset":"lotus-4-4-6","status":"active","cycles":4,"cycle_seconds":14,"planned_seconds":56,"mindful_seconds":0,"started_at":"2026-12-26T12:00:00Z"}""")
            } else {
                jsonResponse(200, json)
            }
        }
        val client = RitualStreamClient(transport = stub)
        val presets = client.presets()
        assertEquals(true, presets.first().isDefault)
        assertEquals(14, presets.first().cycleSeconds)
        val session = client.startSession("lotus-4-4-6", cycles = 4)
        assertEquals("s1", session.id)
        assertNull(session.completedAt)
        assertEquals(4, bodyJson(stub.requests[1]).get("cycles").asInt)
        assertThrows(ServiceClientException.InvalidRequest::class.java) { client.startSession("lotus-4-4-6", cycles = 31) }
        assertThrows(ServiceClientException.InvalidRequest::class.java) { client.session("../x") }
        assertThrows(ServiceClientException.InvalidRequest::class.java) { client.collectStream("s1", maxEvents = 0) }
    }

    @Test
    fun ritualStreamClientEvaluatesSchedule() {
        val stub = StubTransport {
            jsonResponse(200, """{"should_notify":false,"in_quiet_hours":true,"next_window_utc":"2026-12-27T07:00:00Z","local_time":"23:30","timezone":"UTC","enabled":true}""")
        }
        val decision = RitualStreamClient(transport = stub).evaluateSchedule(
            ScheduleEvaluationRequest(at = "2026-12-26T23:30:00Z", ritualTime = "23:00"),
        )
        assertEquals("2026-12-27T07:00:00Z", decision.nextWindowUtc)
        assertTrue(decision.inQuietHours)
        assertEquals("/api/v1/schedules/evaluate", stub.requests.first().url.path)
        assertEquals("23:00", bodyJson(stub.requests.first()).get("ritual_time").asString)
    }
}
