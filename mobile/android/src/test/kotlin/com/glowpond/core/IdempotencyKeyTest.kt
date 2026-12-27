package com.glowpond.core

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** Sanctuary stand-in that honors Idempotency-Key the way the Sanctuary API does. */
class IdempotentFakeSanctuary {
    val calmByDay = mutableMapOf<String, Long>()
    var reflectionCount = 0
    var comfortUpdates = 0
    val stored = mutableMapOf<String, Triple<String, Int, String>>()
    val keysSeen = mutableListOf<String>()

    /** Drop the response after applying the write, leaving the key completed server-side. */
    var dropResponseAfterApply = false

    /** Respond 409 as if an earlier attempt with the same key were still processing. */
    var respondInProgressOnce = false
    var respondMismatch = false

    private fun fingerprint(request: HTTPRequest): String =
        request.method + " " + request.url.path + " " + (request.body ?: "")

    fun transport(): StubTransport = StubTransport { request ->
        val path = request.url.path
        val isWrite = request.method == "POST" || request.method == "PUT"
        if (!isWrite) {
            when {
                path.endsWith("/sessions") -> {
                    val items = calmByDay.entries.sortedByDescending { it.key }.joinToString(",") { (day, ms) ->
                        "{\"id\":1,\"profile_id\":1,\"session_day\":\"$day\",\"intention_text\":\"\",\"target_minutes\":5,\"calm_ms\":$ms,\"completed\":false,\"scene\":\"mist\"}"
                    }
                    jsonResponse(200, "{\"sessions\":[$items]}")
                }
                path.endsWith("/reflections") -> jsonResponse(200, "{\"reflections\":[]}")
                else -> jsonResponse(404, "{\"error\":\"not found\"}")
            }
        } else {
            val key = request.headers.entries.firstOrNull { it.key.equals("Idempotency-Key", ignoreCase = true) }?.value
            if (key == null) {
                apply(request)
            } else {
                keysSeen.add(key)
                val previous = stored[key]
                when {
                    respondMismatch -> jsonResponse(422, "{\"error\":\"Idempotency-Key was already used with a different request\"}")
                    respondInProgressOnce -> {
                        respondInProgressOnce = false
                        jsonResponse(409, "{\"error\":\"A request with this Idempotency-Key is still being processed\"}")
                    }
                    previous != null && previous.first != fingerprint(request) ->
                        jsonResponse(422, "{\"error\":\"Idempotency-Key was already used with a different request\"}")
                    previous != null ->
                        jsonResponse(previous.second, previous.third, mapOf("Idempotency-Replayed" to "true"))
                    else -> {
                        val response = apply(request)
                        stored[key] = Triple(fingerprint(request), response.statusCode, response.body)
                        if (dropResponseAfterApply) {
                            dropResponseAfterApply = false
                            throw ServiceClientException.Transport("connection dropped after write")
                        }
                        response
                    }
                }
            }
        }
    }

    private fun apply(request: HTTPRequest): HTTPResponse {
        val path = request.url.path
        return when {
            path.endsWith("/sessions") -> {
                val body = bodyJson(request)
                val day = body.get("session_day")?.asString ?: ""
                calmByDay[day] = (calmByDay[day] ?: 0L) + (body.get("calm_ms_delta")?.asLong ?: 0L)
                jsonResponse(200, SESSION_JSON)
            }
            path.endsWith("/reflections") -> {
                reflectionCount += 1
                jsonResponse(201, "{\"id\":1,\"profile_id\":1,\"session_day\":\"2026-12-26\",\"mood_tag\":\"calm\",\"note_text\":\"ok\"}")
            }
            path.endsWith("/comfort") -> {
                comfortUpdates += 1
                jsonResponse(200, "{\"profile_id\":1,\"motion\":\"still\",\"theme\":\"mist\",\"text_density\":\"standard\",\"reduce_motion_override\":true}")
            }
            else -> jsonResponse(404, "{\"error\":\"not found\"}")
        }
    }
}

class IdempotencyKeyTest {
    @Test
    fun enqueueAssignsStableKeyThatSurvivesPersistence() {
        val queue = OfflineSyncQueue()
        val calm = queue.enqueue(1, PendingMutation.RecordCalm(RecordCalmRequest("2026-12-26", 60_000)), id = "entry-a")
        val note = queue.enqueue(1, PendingMutation.AddReflection(AddReflectionRequest("2026-12-26", noteText = "Quiet")))
        assertEquals("entry-a", calm.effectiveIdempotencyKey)
        assertTrue(note.effectiveIdempotencyKey.isNotEmpty())
        assertNotEquals(calm.effectiveIdempotencyKey, note.effectiveIdempotencyKey)

        val restored = OfflineSyncQueue.decode(queue.encoded())
        assertEquals(queue.entries.map { it.effectiveIdempotencyKey }, restored.entries.map { it.effectiveIdempotencyKey })
        assertEquals(queue, restored)
        assertTrue(queue.encoded().contains("idempotency_key"))
    }

    @Test
    fun legacyQueueWithoutKeysFallsBackToEntryId() {
        val legacy = """
            {"entries":[{"id":"legacy-1","profile_id":1,"sequence":1,"attempts":1,"delivery_uncertain":true,
              "mutation":{"type":"record_calm","session_day":"2026-12-26","calm_ms_delta":60000}}],
             "next_sequence":2,"max_attempts":5}
        """.trimIndent()
        val queue = OfflineSyncQueue.decode(legacy)
        assertEquals(1, queue.count)
        assertNull(queue.entries[0].idempotencyKey)
        assertEquals("legacy-1", queue.entries[0].effectiveIdempotencyKey)
    }

    @Test
    fun clientSendsIdempotencyKeyAndValidatesIt() {
        val stub = StubTransport { jsonResponse(200, SESSION_JSON) }
        val client = SanctuarySyncClient(transport = stub)
        client.recordCalm(1, RecordCalmRequest("2026-12-26", 1_000), idempotencyKey = "key-1")
        client.recordCalm(1, RecordCalmRequest("2026-12-26", 1_000))
        assertEquals("key-1", stub.requests[0].headers["Idempotency-Key"])
        assertNull(stub.requests[1].headers["Idempotency-Key"])

        assertThrows(ServiceClientException.InvalidRequest::class.java) {
            client.addReflection(1, AddReflectionRequest("2026-12-26", noteText = "Hi"), idempotencyKey = "bad key")
        }
        assertEquals(2, stub.requests.size)
    }

    @Test
    fun retryAfterLostResponseReplaysInsteadOfDoubleCounting() {
        val server = IdempotentFakeSanctuary()
        server.dropResponseAfterApply = true
        val client = SanctuarySyncClient(transport = server.transport())
        val queue = OfflineSyncQueue()
        val entry = queue.enqueue(1, PendingMutation.RecordCalm(RecordCalmRequest("2026-12-26", 60_000)), id = "calm-1")

        val first = queue.flush(client)
        assertTrue(first.stoppedByConnectivity)
        assertEquals(60_000L, server.calmByDay["2026-12-26"])

        // Another device adds calm time, so the baseline heuristic alone could not
        // tell whether this entry landed; the idempotency key makes the retry safe.
        server.calmByDay["2026-12-26"] = 75_000L
        val second = queue.flush(client)
        assertEquals(1, second.delivered)
        assertTrue(queue.isEmpty)
        assertEquals(75_000L, server.calmByDay["2026-12-26"])
        assertEquals(listOf(entry.effectiveIdempotencyKey, entry.effectiveIdempotencyKey), server.keysSeen)
    }

    @Test
    fun reflectionRetryAfterLostResponseStoresNoteOnce() {
        val server = IdempotentFakeSanctuary()
        server.dropResponseAfterApply = true
        val client = SanctuarySyncClient(transport = server.transport())
        val queue = OfflineSyncQueue()
        queue.enqueue(1, PendingMutation.AddReflection(AddReflectionRequest("2026-12-26", noteText = "Soft rain")))

        queue.flush(client)
        val second = queue.flush(client)
        assertEquals(1, second.delivered)
        assertEquals(1, server.reflectionCount)
        assertEquals(1, server.keysSeen.toSet().size)
    }

    @Test
    fun inProgressConflictIsRetriedWithSameKey() {
        val server = IdempotentFakeSanctuary()
        server.respondInProgressOnce = true
        val client = SanctuarySyncClient(transport = server.transport())
        val queue = OfflineSyncQueue()
        queue.enqueue(1, PendingMutation.UpdateComfort(UpdateComfortRequest(motion = MotionLevel.STILL)), id = "comfort-1")

        val first = queue.flush(client)
        assertTrue(first.stoppedByConnectivity)
        assertEquals(0, first.rejected.size)
        assertEquals(1, queue.entries.first().attempts)

        val second = queue.flush(client)
        assertEquals(1, second.delivered)
        assertEquals(1, server.comfortUpdates)
        assertEquals(listOf("comfort-1", "comfort-1"), server.keysSeen)
    }

    @Test
    fun keyMismatchIsRejectedAndDropped() {
        val server = IdempotentFakeSanctuary()
        server.respondMismatch = true
        val client = SanctuarySyncClient(transport = server.transport())
        val queue = OfflineSyncQueue()
        queue.enqueue(1, PendingMutation.RecordCalm(RecordCalmRequest("2026-12-26", 1_000)), id = "mismatch")

        val report = queue.flush(client)
        assertEquals(listOf("mismatch"), report.rejected.map { it.id })
        assertFalse(report.stoppedByConnectivity)
        assertTrue(queue.isEmpty)
    }
}
