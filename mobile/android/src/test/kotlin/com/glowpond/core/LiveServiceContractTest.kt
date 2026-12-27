package com.glowpond.core

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Assumptions.assumeTrue
import org.junit.jupiter.api.Test
import java.net.URI
import java.time.Instant

/**
 * Live contract checks against locally running services.
 * Enabled only when GLOWPOND_LIVE_SANCTUARY_URL and GLOWPOND_LIVE_RITUAL_URL are set.
 */
class LiveServiceContractTest {
    private fun liveUrls(): Pair<URI, URI> {
        val sanctuary = System.getenv("GLOWPOND_LIVE_SANCTUARY_URL")
        val ritual = System.getenv("GLOWPOND_LIVE_RITUAL_URL")
        assumeTrue(!sanctuary.isNullOrBlank() && !ritual.isNullOrBlank(), "Live service URLs not configured")
        return URI(sanctuary) to URI(ritual)
    }

    @Test
    fun sanctuaryApiContract() {
        val (sanctuaryUrl, _) = liveUrls()
        val client = SanctuarySyncClient(baseUrl = sanctuaryUrl)
        assertTrue(client.isHealthy())

        val profile = client.profile(1)
        assertEquals(1, profile.id)
        assertNotNull(profile.comfort)

        val day = "2026-12-27"
        val before = client.sessions(1, limit = 90).firstOrNull { it.sessionDay == day }?.calmMs ?: 0L
        val recorded = client.recordCalm(
            1,
            RecordCalmRequest(day, 60_000, intentionText = "Evening lotus", targetMinutes = 5, scene = PondScene.MOONLIT),
        )
        assertEquals(before + 60_000, recorded.calmMs)
        assertEquals(PondScene.MOONLIT, recorded.scene)

        val note = client.addReflection(1, AddReflectionRequest(day, ReflectionMood.GROUNDED, "Listened to the rain"))
        assertEquals("grounded", note.moodTag)
        assertTrue(client.reflections(1).any { it.id == note.id })

        val comfort = client.updateComfort(1, UpdateComfortRequest(theme = ColorPalette.PAPER, textDensity = TextDensity.SPACIOUS))
        assertEquals(ColorPalette.PAPER, comfort.theme)
        assertEquals(TextDensity.SPACIOUS, comfort.textDensity)

        val first = client.sync(1, SyncRequest(deviceId = "kotlin-live", platform = SyncPlatform.ANDROID, clientRevision = 1))
        assertFalse(first.unchanged)
        val snapshot = first.snapshot
        assertNotNull(snapshot)
        assertEquals(ColorPalette.PAPER, snapshot!!.profile.comfort?.theme)
        assertEquals(64, first.stateHash.length)

        val second = client.sync(
            1,
            SyncRequest(deviceId = "kotlin-live", platform = SyncPlatform.ANDROID, clientRevision = 2, knownStateHash = first.stateHash),
        )
        assertTrue(second.unchanged)
        assertEquals(first.stateHash, second.stateHash)

        val export = client.exportProfile(1)
        val outcome = SanctuaryReconciler.reconcile(LotusState(day = day), ComfortSettings(), export, day = day)
        assertEquals(before + 60_000, outcome.lotus.todayMs)
        assertEquals(ColorPalette.PAPER, outcome.comfort.theme)

        val queue = OfflineSyncQueue()
        queue.enqueue(1, PendingMutation.RecordCalm(RecordCalmRequest(day, 30_000)), baselineCalmMs = before + 60_000)
        val report = queue.flush(client)
        assertEquals(1, report.delivered)
        val after = client.sessions(1, limit = 90).firstOrNull { it.sessionDay == day }?.calmMs
        assertEquals(before + 90_000, after)

        val missing = assertThrows(ServiceClientException.HttpStatus::class.java) { client.profile(999_999) }
        assertEquals(404, missing.statusCode)
    }

    @Test
    fun ritualStreamContract() {
        val (_, ritualUrl) = liveUrls()
        val client = RitualStreamClient(baseUrl = ritualUrl)
        assertTrue(client.isHealthy())
        val presets = client.presets()
        assertEquals(BreathPreset.builtIn.map { it.slug }, presets.map { it.slug })
        for (preset in presets) {
            val local = BreathPreset.builtIn.first { it.slug == preset.slug }
            assertEquals(local.cycleDurationSeconds, preset.cycleSeconds)
        }

        val session = client.startSession("box-4-4-4-4", cycles = 1)
        assertEquals("active", session.status)
        assertEquals(16, session.plannedSeconds)
        val events = client.collectStream(session.id, maxEvents = 3)
        assertEquals(3, events.size)
        val engine = BreathCadenceEngine.of(presets.first { it.slug == "box-4-4-4-4" }, cycles = 1)
        for (event in events) {
            val phase = event as RitualStreamEvent.Phase
            assertEquals(engine.window(phase.event.window.elapsedSeconds), phase.event.window)
        }
        assertEquals(session.id, client.session(session.id).id)
        assertEquals("completed", client.completeSession(session.id).status)

        val remote = client.evaluateSchedule(
            ScheduleEvaluationRequest(
                at = "2026-12-26T23:30:00Z", timezone = "UTC",
                quietHoursStart = "22:00", quietHoursEnd = "07:00", ritualTime = "23:00", enabled = true,
            ),
        )
        val local = RitualScheduleEvaluator.evaluate(
            at = Instant.parse("2026-12-26T23:30:00Z"), timezone = "UTC",
            quietHoursStart = "22:00", quietHoursEnd = "07:00", ritualTime = "23:00", enabled = true,
        )
        assertEquals(local, remote)
        assertEquals("2026-12-27T07:00:00Z", remote.nextWindowUtc)

        val portOfSpain = client.evaluateSchedule(
            ScheduleEvaluationRequest(
                at = "2026-12-26T02:00:00Z", timezone = "America/Port_of_Spain",
                quietHoursStart = "22:00", quietHoursEnd = "07:00", ritualTime = "08:00", enabled = true,
            ),
        )
        assertEquals(
            RitualScheduleEvaluator.evaluate(
                at = Instant.parse("2026-12-26T02:00:00Z"), timezone = "America/Port_of_Spain",
                quietHoursStart = "22:00", quietHoursEnd = "07:00", ritualTime = "08:00", enabled = true,
            ),
            portOfSpain,
        )
    }
}
