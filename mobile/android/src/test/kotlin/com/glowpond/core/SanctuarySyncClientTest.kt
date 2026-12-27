package com.glowpond.core

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.net.URI

class SanctuarySyncClientTest {
    @Test
    fun decodesExportSnapshotWithSnakeCaseKeys() {
        val stub = StubTransport { jsonResponse(200, exportJson) }
        val export = SanctuarySyncClient(transport = stub).exportProfile(1)
        assertEquals("glowpond.sanctuary.v1", export.schemaVersion)
        assertEquals("Natalia", export.profile.displayName)
        assertEquals(ColorPalette.PAPER, export.profile.comfort?.theme)
        assertEquals(TextDensity.SPACIOUS, export.profile.comfort?.textDensity)
        assertEquals(120_000L, export.sessions.first().calmMs)
        assertEquals(PondScene.DAWN, export.sessions.first().scene)
        assertEquals("grateful", export.reflections.first().moodTag)
        assertEquals(true, export.soundPresets.first().isDefault)
        assertNull(export.soundPresets.first().profileId)
        assertEquals("/api/v1/profiles/1/export", stub.requests.first().url.path)
    }

    @Test
    fun recordCalmSendsSnakeCaseBody() {
        val stub = StubTransport { jsonResponse(200, SESSION_JSON) }
        val client = SanctuarySyncClient(baseUrl = URI("http://localhost:8090/"), transport = stub)
        val session = client.recordCalm(
            1,
            RecordCalmRequest("2026-12-26", 60_000, intentionText = "Slow down", targetMinutes = 5, scene = PondScene.DAWN),
        )
        assertEquals("Unfurling", session.lotusStage)
        val request = stub.requests.first()
        assertEquals("POST", request.method)
        assertEquals("http://localhost:8090/api/v1/profiles/1/sessions", request.url.toString())
        assertEquals("application/json", request.headers["Content-Type"])
        val body = bodyJson(request)
        assertEquals("2026-12-26", body.get("session_day").asString)
        assertEquals(60_000, body.get("calm_ms_delta").asInt)
        assertEquals("Slow down", body.get("intention_text").asString)
        assertEquals("dawn", body.get("scene").asString)
    }

    @Test
    fun recordCalmOmitsOptionalFieldsWhenAbsent() {
        val stub = StubTransport { jsonResponse(200, SESSION_JSON) }
        SanctuarySyncClient(transport = stub).recordCalm(1, RecordCalmRequest("2026-12-26", 1_000))
        val body = bodyJson(stub.requests.first())
        assertFalse(body.has("intention_text"))
        assertFalse(body.has("scene"))
        assertFalse(body.has("target_minutes"))
    }

    @Test
    fun recordCalmValidatesBeforeSending() {
        val stub = StubTransport { jsonResponse(200, SESSION_JSON) }
        val client = SanctuarySyncClient(transport = stub)
        val badDay = assertThrows(ServiceClientException.InvalidRequest::class.java) {
            client.recordCalm(1, RecordCalmRequest("26-12-2026", 1))
        }
        assertTrue(badDay.message!!.contains("YYYY-MM-DD"))
        assertThrows(ServiceClientException.InvalidRequest::class.java) {
            client.recordCalm(0, RecordCalmRequest("2026-12-26", 1))
        }
        assertThrows(ServiceClientException.InvalidRequest::class.java) {
            client.recordCalm(1, RecordCalmRequest("2026-12-26", LotusState.MAX_DAILY_MS + 1))
        }
        assertThrows(ServiceClientException.InvalidRequest::class.java) {
            client.recordCalm(1, RecordCalmRequest("2026-12-26", 1, intentionText = "x".repeat(41)))
        }
        assertTrue(stub.requests.isEmpty())
    }

    @Test
    fun listsSessionsAndReflectionsWithLimits() {
        val stub = StubTransport { request ->
            if (request.url.path.endsWith("/sessions")) jsonResponse(200, "{\"sessions\":[" + SESSION_JSON.trim() + "]}")
            else jsonResponse(200, """{"reflections":[{"id":3,"profile_id":1,"session_day":"2026-12-26","mood_tag":"grateful","note_text":"Warm tea"}]}""")
        }
        val client = SanctuarySyncClient(transport = stub)
        assertEquals(1, client.sessions(1, limit = 7).size)
        assertEquals("limit=7", stub.requests[0].url.query)
        assertEquals("Warm tea", client.reflections(1).first().noteText)
        assertEquals("limit=20", stub.requests[1].url.query)
    }

    @Test
    fun addsReflectionAndUpdatesComfort() {
        val stub = StubTransport { request ->
            if (request.method == "PUT") {
                jsonResponse(200, """{"profile_id":1,"motion":"still","theme":"contrast","text_density":"standard","reduce_motion_override":true}""")
            } else {
                jsonResponse(201, """{"id":9,"profile_id":1,"session_day":"2026-12-26","mood_tag":"tender","note_text":"Soft light"}""")
            }
        }
        val client = SanctuarySyncClient(transport = stub)
        val note = client.addReflection(1, AddReflectionRequest("2026-12-26", ReflectionMood.TENDER, "Soft light"))
        assertEquals(9, note.id)
        assertEquals("tender", bodyJson(stub.requests[0]).get("mood_tag").asString)
        val comfort = client.updateComfort(1, UpdateComfortRequest(theme = ColorPalette.CONTRAST, reduceMotionOverride = true))
        assertEquals(ColorPalette.CONTRAST, comfort.theme)
        assertTrue(comfort.reduceMotionOverride)
        assertEquals("PUT", stub.requests[1].method)
        val body = bodyJson(stub.requests[1])
        assertEquals("contrast", body.get("theme").asString)
        assertFalse(body.has("motion"))
    }

    @Test
    fun syncSendsIfNoneMatchAndHandles304() {
        val stub = StubTransport { HTTPResponse(statusCode = 304, headers = mapOf("Etag" to "\"abc123\"")) }
        val result = SanctuarySyncClient(transport = stub).sync(
            1,
            SyncRequest(deviceId = "pixel-1", platform = SyncPlatform.ANDROID, clientRevision = 7, knownStateHash = "abc123"),
        )
        assertTrue(result.unchanged)
        assertNull(result.snapshot)
        assertEquals("abc123", result.stateHash)
        assertEquals(7, result.checkpoint.clientRevision)
        assertEquals("android", result.checkpoint.platform)
        assertEquals("\"abc123\"", stub.requests.first().headers["If-None-Match"])
        val body = bodyJson(stub.requests[0])
        assertEquals("pixel-1", body.get("device_id").asString)
        assertEquals("android", body.get("platform").asString)
        assertEquals(7, body.get("client_revision").asInt)
        assertEquals("abc123", body.get("known_state_hash").asString)
    }

    @Test
    fun syncDecodesChangedSnapshot() {
        val payload = """{"state_hash":"h1","unchanged":false,"checkpoint":{"profile_id":1,"device_id":"pixel-1","platform":"android","client_revision":2,"state_hash":"h1","last_synced_at":"2026-12-26T10:00:00Z"},"snapshot":""" + exportJson + "}"
        val stub = StubTransport { jsonResponse(200, payload, headers = mapOf("ETag" to "\"h1\"")) }
        val result = SanctuarySyncClient(transport = stub).sync(1, SyncRequest(deviceId = "pixel-1"))
        assertFalse(result.unchanged)
        assertEquals("h1", result.stateHash)
        assertEquals(1, result.snapshot?.sessions?.size)
        assertEquals("2026-12-26T10:00:00Z", result.checkpoint.lastSyncedAt)
        assertNull(stub.requests.first().headers["If-None-Match"])
    }

    @Test
    fun syncReportsUnchangedBodyWhenServerReturns200() {
        val payload = """{"state_hash":"h2","unchanged":true,"checkpoint":{"profile_id":1,"device_id":"pixel-1","platform":"android","client_revision":3,"state_hash":"h2"},"snapshot":null}"""
        val stub = StubTransport { jsonResponse(200, payload) }
        val result = SanctuarySyncClient(transport = stub).sync(1, SyncRequest(deviceId = "pixel-1", knownStateHash = "h2"))
        assertTrue(result.unchanged)
        assertNull(result.snapshot)
    }

    @Test
    fun syncValidatesDeviceId() {
        val stub = StubTransport { jsonResponse(200, "{}") }
        val client = SanctuarySyncClient(transport = stub)
        assertThrows(ServiceClientException.InvalidRequest::class.java) { client.sync(1, SyncRequest(deviceId = "  ")) }
        assertThrows(ServiceClientException.InvalidRequest::class.java) { client.sync(1, SyncRequest(deviceId = "d".repeat(81))) }
        assertThrows(ServiceClientException.InvalidRequest::class.java) { client.sync(1, SyncRequest(deviceId = "ok", clientRevision = -1)) }
        assertTrue(stub.requests.isEmpty())
    }

    @Test
    fun serverValidationErrorSurfacesMessage() {
        val stub = StubTransport { jsonResponse(404, """{"error":"Profile 9 not found"}""") }
        val error = assertThrows(ServiceClientException.HttpStatus::class.java) {
            SanctuarySyncClient(transport = stub).profile(9)
        }
        assertEquals(404, error.statusCode)
        assertEquals("Profile 9 not found", error.serverMessage)
    }

    @Test
    fun malformedJsonRaisesDecodingError() {
        val stub = StubTransport { jsonResponse(200, "not json") }
        assertThrows(ServiceClientException.Decoding::class.java) {
            SanctuarySyncClient(transport = stub).profile(1)
        }
    }

    @Test
    fun reflectionLengthValidation() {
        val stub = StubTransport { jsonResponse(201, "{}") }
        val client = SanctuarySyncClient(transport = stub)
        assertThrows(ServiceClientException.InvalidRequest::class.java) {
            client.addReflection(1, AddReflectionRequest("2026-12-26", noteText = "   "))
        }
        assertThrows(ServiceClientException.InvalidRequest::class.java) {
            client.addReflection(1, AddReflectionRequest("2026-12-26", noteText = "a".repeat(281)))
        }
        assertTrue(stub.requests.isEmpty())
    }

    @Test
    fun baseUrlWithPathPrefixIsPreserved() {
        val url = ServiceUrls.join(URI("https://pond.example/glowpond/"), "/api/v1/presets", listOf("q" to "a b"))
        assertEquals("https://pond.example/glowpond/api/v1/presets?q=a+b", url.toString())
        assertThrows(ServiceClientException.InvalidBaseUrl::class.java) {
            ServiceUrls.join(URI("ftp://pond.example"), "/x")
        }
    }
}
