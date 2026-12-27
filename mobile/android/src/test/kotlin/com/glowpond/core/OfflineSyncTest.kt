package com.glowpond.core

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** In-memory Sanctuary API stand-in that applies additive calm time like the real service. */
class FakeSanctuary {
    val calmByDay = mutableMapOf<String, Long>()
    val reflections = mutableListOf<Triple<String, String, String>>()
    var comfortUpdates = 0
    var offline = false
    var failNextSessionAfterApply = false
    var rejectReflections = false
    var sessionPosts = 0

    fun transport(): StubTransport = StubTransport { request ->
        if (offline) throw ServiceClientException.Transport("offline")
        val path = request.url.path
        when {
            path.endsWith("/sessions") && request.method == "POST" -> {
                sessionPosts += 1
                val body = bodyJson(request)
                val day = body.get("session_day")?.asString ?: ""
                val delta = body.get("calm_ms_delta")?.asLong ?: 0L
                calmByDay[day] = (calmByDay[day] ?: 0L) + delta
                if (failNextSessionAfterApply) {
                    failNextSessionAfterApply = false
                    throw ServiceClientException.Transport("connection dropped after write")
                }
                jsonResponse(200, SESSION_JSON)
            }
            path.endsWith("/sessions") -> {
                val items = calmByDay.entries.sortedByDescending { it.key }.joinToString(",") { (day, ms) ->
                    "{\"id\":1,\"profile_id\":1,\"session_day\":\"$day\",\"intention_text\":\"\",\"target_minutes\":5,\"calm_ms\":$ms,\"completed\":false,\"scene\":\"mist\"}"
                }
                jsonResponse(200, "{\"sessions\":[$items]}")
            }
            path.endsWith("/reflections") && request.method == "POST" -> {
                if (rejectReflections) {
                    jsonResponse(400, """{"error":"note_text cannot be empty"}""")
                } else {
                    val body = bodyJson(request)
                    reflections.add(
                        Triple(
                            body.get("session_day")?.asString ?: "",
                            body.get("mood_tag")?.asString ?: "calm",
                            body.get("note_text")?.asString ?: "",
                        ),
                    )
                    jsonResponse(201, """{"id":1,"profile_id":1,"session_day":"2026-12-26","mood_tag":"calm","note_text":"ok"}""")
                }
            }
            path.endsWith("/reflections") -> {
                val items = reflections.mapIndexed { index, note ->
                    "{\"id\":" + (index + 1) + ",\"profile_id\":1,\"session_day\":\"" + note.first + "\",\"mood_tag\":\"" + note.second + "\",\"note_text\":\"" + note.third + "\"}"
                }.joinToString(",")
                jsonResponse(200, "{\"reflections\":[$items]}")
            }
            path.endsWith("/comfort") -> {
                comfortUpdates += 1
                jsonResponse(200, """{"profile_id":1,"motion":"still","theme":"mist","text_density":"standard","reduce_motion_override":true}""")
            }
            else -> jsonResponse(404, """{"error":"not found"}""")
        }
    }
}

class OfflineSyncQueueTest {
    @Test
    fun queueKeepsCaptureOrderAndPersists() {
        val queue = OfflineSyncQueue()
        queue.enqueue(1, PendingMutation.RecordCalm(RecordCalmRequest("2026-12-26", 60_000)), baselineCalmMs = 0, id = "a")
        queue.enqueue(1, PendingMutation.AddReflection(AddReflectionRequest("2026-12-26", noteText = "Quiet evening")), id = "b")
        assertEquals(listOf("a", "b"), queue.entries.map { it.id })
        assertEquals(60_000L, queue.pendingCalmMs(1, "2026-12-26"))
        assertEquals(0L, queue.pendingCalmMs(2, "2026-12-26"))

        val restored = OfflineSyncQueue.decode(queue.encoded())
        assertEquals(queue, restored)
        assertTrue(queue.encoded().contains("next_sequence"), queue.encoded())
    }

    @Test
    fun persistedQueueKeepsComfortAndUncertainty() {
        val queue = OfflineSyncQueue()
        queue.enqueue(1, PendingMutation.UpdateComfort(UpdateComfortRequest(motion = MotionLevel.STILL, reduceMotionOverride = true)), id = "c")
        val restored = OfflineSyncQueue.decode(queue.encoded())
        val mutation = restored.entries.single().mutation as PendingMutation.UpdateComfort
        assertEquals(MotionLevel.STILL, mutation.request.motion)
        assertEquals(true, mutation.request.reduceMotionOverride)
        assertEquals(null, mutation.request.theme)
    }

    @Test
    fun latestComfortUpdateReplacesEarlierPendingOne() {
        val queue = OfflineSyncQueue()
        queue.enqueue(1, PendingMutation.UpdateComfort(UpdateComfortRequest(motion = MotionLevel.GENTLE)), id = "c1")
        queue.enqueue(1, PendingMutation.RecordCalm(RecordCalmRequest("2026-12-26", 1_000)), id = "s1")
        queue.enqueue(1, PendingMutation.UpdateComfort(UpdateComfortRequest(motion = MotionLevel.STILL)), id = "c2")
        queue.enqueue(2, PendingMutation.UpdateComfort(UpdateComfortRequest(theme = ColorPalette.PAPER)), id = "c3")
        assertEquals(listOf("s1", "c2", "c3"), queue.entries.map { it.id })
    }

    @Test
    fun flushDeliversInOrderAndClearsQueue() {
        val server = FakeSanctuary()
        val client = SanctuarySyncClient(transport = server.transport())
        val queue = OfflineSyncQueue()
        queue.enqueue(1, PendingMutation.RecordCalm(RecordCalmRequest("2026-12-26", 60_000)), baselineCalmMs = 0)
        queue.enqueue(1, PendingMutation.RecordCalm(RecordCalmRequest("2026-12-26", 30_000)), baselineCalmMs = 60_000)
        queue.enqueue(1, PendingMutation.AddReflection(AddReflectionRequest("2026-12-26", ReflectionMood.RESTED, "Rested")))
        queue.enqueue(1, PendingMutation.UpdateComfort(UpdateComfortRequest(motion = MotionLevel.STILL, reduceMotionOverride = true)))

        val report = queue.flush(client)
        assertEquals(4, report.delivered)
        assertEquals(0, report.remaining)
        assertTrue(queue.isEmpty)
        assertEquals(90_000L, server.calmByDay["2026-12-26"])
        assertEquals(1, server.reflections.size)
        assertEquals(1, server.comfortUpdates)
    }

    @Test
    fun flushStopsWhileOfflineAndKeepsEntries() {
        val server = FakeSanctuary()
        server.offline = true
        val client = SanctuarySyncClient(transport = server.transport())
        val queue = OfflineSyncQueue()
        queue.enqueue(1, PendingMutation.RecordCalm(RecordCalmRequest("2026-12-26", 60_000)), baselineCalmMs = 0)
        queue.enqueue(1, PendingMutation.AddReflection(AddReflectionRequest("2026-12-26", noteText = "Later")))

        val report = queue.flush(client)
        assertTrue(report.stoppedByConnectivity)
        assertEquals(2, report.remaining)
        assertEquals(1, queue.entries.first().attempts)
        assertEquals(true, queue.entries.first().deliveryUncertain)

        server.offline = false
        val second = queue.flush(client)
        assertEquals(2, second.delivered)
        assertTrue(queue.isEmpty)
    }

    @Test
    fun retryAfterUncertainDeliveryDoesNotDoubleCountCalmTime() {
        val server = FakeSanctuary()
        server.failNextSessionAfterApply = true
        val client = SanctuarySyncClient(transport = server.transport())
        val queue = OfflineSyncQueue()
        queue.enqueue(1, PendingMutation.RecordCalm(RecordCalmRequest("2026-12-26", 60_000)), baselineCalmMs = 0)

        val first = queue.flush(client)
        assertTrue(first.stoppedByConnectivity)
        assertEquals(60_000L, server.calmByDay["2026-12-26"])

        val second = queue.flush(client)
        assertEquals(1, second.skippedAsAlreadyApplied)
        assertEquals(0, second.delivered)
        assertTrue(queue.isEmpty)
        assertEquals(60_000L, server.calmByDay["2026-12-26"])
        assertEquals(1, server.sessionPosts)
    }

    @Test
    fun uncertainReflectionIsNotDuplicated() {
        val server = FakeSanctuary()
        server.reflections.add(Triple("2026-12-26", "calm", "Already saved"))
        val client = SanctuarySyncClient(transport = server.transport())
        val queue = OfflineSyncQueue(
            entries = listOf(
                QueuedMutation(
                    id = "r",
                    profileId = 1,
                    sequence = 1,
                    attempts = 1,
                    mutation = PendingMutation.AddReflection(AddReflectionRequest("2026-12-26", noteText = "Already saved")),
                    deliveryUncertain = true,
                ),
            ),
        )
        val report = queue.flush(client)
        assertEquals(1, report.skippedAsAlreadyApplied)
        assertEquals(1, server.reflections.size)
    }

    @Test
    fun rejectedWritesAreDroppedAndReported() {
        val server = FakeSanctuary()
        server.rejectReflections = true
        val client = SanctuarySyncClient(transport = server.transport())
        val queue = OfflineSyncQueue()
        queue.enqueue(1, PendingMutation.AddReflection(AddReflectionRequest("2026-12-26", noteText = "x")), id = "bad")
        queue.enqueue(1, PendingMutation.RecordCalm(RecordCalmRequest("2026-12-26", 5_000)), baselineCalmMs = 0, id = "good")

        val report = queue.flush(client)
        assertEquals(listOf("bad"), report.rejected.map { it.id })
        assertEquals(1, report.delivered)
        assertTrue(queue.isEmpty)
    }

    @Test
    fun exhaustedRetriesAreRejected() {
        val server = FakeSanctuary()
        server.offline = true
        val client = SanctuarySyncClient(transport = server.transport())
        val queue = OfflineSyncQueue(maxAttempts = 2)
        queue.enqueue(1, PendingMutation.RecordCalm(RecordCalmRequest("2026-12-26", 5_000)), baselineCalmMs = 0, id = "slow")
        assertTrue(queue.flush(client).stoppedByConnectivity)
        val second = queue.flush(client)
        assertEquals(listOf("slow"), second.rejected.map { it.id })
        assertFalse(second.stoppedByConnectivity)
        assertTrue(queue.isEmpty)
    }
}

class SanctuaryReconcilerTest {
    private fun export(calmMs: Long, intention: String = "Server intention", daysVisited: Int = 4, reduceMotion: Boolean = false): SanctuaryExport {
        val json = """
        {"schema_version":"glowpond.sanctuary.v1",
         "profile":{"id":1,"display_name":"Natalia","preferred_scene":"dusk","daily_target_minutes":10,"days_visited":$daysVisited,"last_visit_day":"2026-12-25","welcomed":true,
           "comfort":{"motion":"flowing","theme":"paper","text_density":"standard","reduce_motion_override":$reduceMotion}},
         "sessions":[{"id":1,"profile_id":1,"session_day":"2026-12-26","intention_text":"$intention","target_minutes":5,"calm_ms":$calmMs,"completed":false,"scene":"dawn"}],
         "reflections":[],"sound_presets":[]}
        """
        return ServiceJson.decode(json, SanctuaryExport::fromJson)
    }

    @Test
    fun serverCalmTimeWinsWhenAheadAndNeverGoesBackwards() {
        val local = LotusState(intention = "Local", target = 5, day = "2026-12-26", todayMs = 60_000, daysVisited = 2)
        val ahead = SanctuaryReconciler.reconcile(local, ComfortSettings(), export(180_000), day = "2026-12-26")
        assertEquals(180_000L, ahead.lotus.todayMs)
        assertTrue(ahead.calmTimeMergedFromServer)
        assertEquals(LotusStage.BLOOMING, ahead.lotus.stage)
        assertEquals(4, ahead.lotus.daysVisited)
        assertEquals(PondScene.DAWN, ahead.lotus.scene)
        assertEquals(ReconciliationOutcome.IntentionSource.SERVER, ahead.intentionSource)

        val behind = SanctuaryReconciler.reconcile(local, ComfortSettings(), export(10_000), day = "2026-12-26")
        assertEquals(60_000L, behind.lotus.todayMs)
        assertFalse(behind.calmTimeMergedFromServer)
        assertEquals(4, behind.lotus.daysVisited)
    }

    @Test
    fun pendingOfflineCalmIsAddedToServerValue() {
        val queue = OfflineSyncQueue()
        queue.enqueue(1, PendingMutation.RecordCalm(RecordCalmRequest("2026-12-26", 120_000, intentionText = "Local edit")), baselineCalmMs = 60_000)
        val local = LotusState(intention = "Local edit", target = 5, day = "2026-12-26", todayMs = 60_000)
        val outcome = SanctuaryReconciler.reconcile(local, ComfortSettings(), export(60_000), pending = queue, day = "2026-12-26")
        assertEquals(180_000L, outcome.lotus.todayMs)
        assertEquals("Local edit", outcome.lotus.intention)
        assertEquals(ReconciliationOutcome.IntentionSource.LOCAL, outcome.intentionSource)
    }

    @Test
    fun completionAndComfortRules() {
        val local = LotusState(target = 5, day = "2026-12-26", todayMs = 0)
        val done = SanctuaryReconciler.reconcile(local, ComfortSettings(), export(300_000, reduceMotion = true), day = "2026-12-26")
        assertEquals("2026-12-26", done.lotus.completedDay)
        assertEquals(ColorPalette.PAPER, done.comfort.theme)
        assertEquals(MotionLevel.STILL, done.comfort.motion)
        assertEquals(ReconciliationOutcome.ComfortSource.SERVER, done.comfortSource)

        val queue = OfflineSyncQueue()
        queue.enqueue(1, PendingMutation.UpdateComfort(UpdateComfortRequest(theme = ColorPalette.CONTRAST)))
        val pending = SanctuaryReconciler.reconcile(local, ComfortSettings(theme = ColorPalette.CONTRAST), export(0), pending = queue, day = "2026-12-26")
        assertEquals(ColorPalette.CONTRAST, pending.comfort.theme)
        assertEquals(ReconciliationOutcome.ComfortSource.LOCAL_PENDING, pending.comfortSource)

        val holder = SanctuaryStateHolder(initialDay = "2026-12-26")
        holder.setSoundsEnabled(true)
        holder.applyReconciled(done.lotus, done.comfort)
        assertEquals(300_000L, holder.state.lotus.todayMs)
        assertFalse(holder.state.soundsEnabled)
    }

    @Test
    fun newDayIgnoresPreviousLocalCalm() {
        val local = LotusState(target = 5, day = "2026-12-25", todayMs = 240_000, daysVisited = 9)
        val outcome = SanctuaryReconciler.reconcile(local, ComfortSettings(), export(30_000, daysVisited = 3), day = "2026-12-26")
        assertEquals("2026-12-26", outcome.lotus.day)
        assertEquals(30_000L, outcome.lotus.todayMs)
        assertEquals(9, outcome.lotus.daysVisited)
    }
}
