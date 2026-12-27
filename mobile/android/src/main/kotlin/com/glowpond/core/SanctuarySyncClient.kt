package com.glowpond.core

import com.google.gson.JsonObject
import java.net.URI

/**
 * Client for the GlowPond Sanctuary Sync & Reflection API (default port 8090).
 *
 * Calls are synchronous; Android callers should invoke them off the main thread.
 */
class SanctuarySyncClient(
    val baseUrl: URI = DEFAULT_BASE_URL,
    private val transport: HTTPTransport = JdkHttpTransport(),
) {
    companion object {
        val DEFAULT_BASE_URL: URI = URI("http://127.0.0.1:8090")

        /** Header carrying a stable key so the server can replay a retried write. */
        const val IDEMPOTENCY_HEADER = "Idempotency-Key"

        private fun idempotencyHeaders(key: String?): Map<String, String> {
            if (key == null) return emptyMap()
            val trimmed = key.trim()
            val valid = trimmed.isNotEmpty() && trimmed.length <= 255 &&
                trimmed.all { it.code in 0x21..0x7E }
            if (!valid) {
                throw ServiceClientException.InvalidRequest(
                    "idempotency key must be 1 to 255 visible ASCII characters without spaces"
                )
            }
            return mapOf(IDEMPOTENCY_HEADER to trimmed)
        }

        private fun profilePath(profileId: Int, suffix: String = ""): String {
            if (profileId <= 0) throw ServiceClientException.InvalidRequest("profile id must be positive")
            return "/api/v1/profiles/$profileId$suffix"
        }
    }

    private fun request(
        method: String,
        path: String,
        query: List<Pair<String, String>> = emptyList(),
        body: JsonObject? = null,
        headers: Map<String, String> = emptyMap(),
    ): HTTPRequest {
        val allHeaders = LinkedHashMap(headers)
        allHeaders["Accept"] = "application/json"
        if (body != null) allHeaders["Content-Type"] = "application/json"
        return HTTPRequest(
            method = method,
            url = ServiceUrls.join(baseUrl, path, query),
            headers = allHeaders,
            body = body?.toString(),
        )
    }

    private fun get(path: String, query: List<Pair<String, String>> = emptyList()): HTTPRequest =
        request("GET", path, query)

    /** `GET /healthz` */
    fun isHealthy(): Boolean = transport.send(get("/healthz")).statusCode == 200

    /** `GET /api/v1/profiles/{id}` */
    fun profile(id: Int): RemoteProfile {
        val response = transport.send(get(profilePath(id)))
        ServiceJson.check(response, 200)
        return ServiceJson.decode(response.body, RemoteProfile::fromJson)
    }

    /** `GET /api/v1/profiles/{id}/sessions` */
    fun sessions(profileId: Int, limit: Int = 30): List<RemoteLotusSession> {
        val response = transport.send(get(profilePath(profileId, "/sessions"), listOf("limit" to limit.toString())))
        ServiceJson.check(response, 200)
        return ServiceJson.decode(response.body) { o -> o.array("sessions").map(RemoteLotusSession::fromJson) }
    }

    /**
     * `POST /api/v1/profiles/{id}/sessions`.
     *
     * Pass the same [idempotencyKey] on every retry of one logical write so the
     * server applies the calm-time delta only once.
     */
    fun recordCalm(profileId: Int, body: RecordCalmRequest, idempotencyKey: String? = null): RemoteLotusSession {
        if (!DayKey.isValid(body.sessionDay)) {
            throw ServiceClientException.InvalidRequest("session_day must use YYYY-MM-DD format")
        }
        if (body.calmMsDelta < 0 || body.calmMsDelta > LotusState.MAX_DAILY_MS) {
            throw ServiceClientException.InvalidRequest("calm_ms_delta must be between 0 and 24 hours")
        }
        if (body.intentionText != null && body.intentionText.length > LotusState.MAX_INTENTION_LENGTH) {
            throw ServiceClientException.InvalidRequest("intention_text must be at most 40 characters")
        }
        val response = transport.send(
            request("POST", profilePath(profileId, "/sessions"), body = body.toJson(), headers = idempotencyHeaders(idempotencyKey))
        )
        ServiceJson.check(response, 200, 201)
        return ServiceJson.decode(response.body, RemoteLotusSession::fromJson)
    }

    /** `GET /api/v1/profiles/{id}/reflections` */
    fun reflections(profileId: Int, limit: Int = 20): List<RemoteReflection> {
        val response = transport.send(get(profilePath(profileId, "/reflections"), listOf("limit" to limit.toString())))
        ServiceJson.check(response, 200)
        return ServiceJson.decode(response.body) { o -> o.array("reflections").map(RemoteReflection::fromJson) }
    }

    /**
     * `POST /api/v1/profiles/{id}/reflections`.
     *
     * Pass the same [idempotencyKey] on every retry of one logical write so the
     * server stores the reflection only once.
     */
    fun addReflection(profileId: Int, body: AddReflectionRequest, idempotencyKey: String? = null): RemoteReflection {
        if (!DayKey.isValid(body.sessionDay)) {
            throw ServiceClientException.InvalidRequest("session_day must use YYYY-MM-DD format")
        }
        val trimmed = body.noteText.trim()
        if (trimmed.isEmpty() || trimmed.length > 280) {
            throw ServiceClientException.InvalidRequest("note_text must be 1 to 280 characters")
        }
        val response = transport.send(
            request("POST", profilePath(profileId, "/reflections"), body = body.toJson(), headers = idempotencyHeaders(idempotencyKey))
        )
        ServiceJson.check(response, 200, 201)
        return ServiceJson.decode(response.body, RemoteReflection::fromJson)
    }

    /** `PUT /api/v1/profiles/{id}/comfort` */
    fun updateComfort(profileId: Int, body: UpdateComfortRequest, idempotencyKey: String? = null): RemoteComfort {
        val response = transport.send(
            request("PUT", profilePath(profileId, "/comfort"), body = body.toJson(), headers = idempotencyHeaders(idempotencyKey))
        )
        ServiceJson.check(response, 200)
        return ServiceJson.decode(response.body, RemoteComfort::fromJson)
    }

    /** `GET /api/v1/profiles/{id}/export` */
    fun exportProfile(profileId: Int): SanctuaryExport {
        val response = transport.send(get(profilePath(profileId, "/export")))
        ServiceJson.check(response, 200)
        return ServiceJson.decode(response.body, SanctuaryExport::fromJson)
    }

    /**
     * `POST /api/v1/profiles/{id}/sync`.
     *
     * When [SyncRequest.knownStateHash] is supplied it is sent as `If-None-Match`. A
     * `304 Not Modified` response is reported as an unchanged result with no snapshot.
     */
    fun sync(profileId: Int, body: SyncRequest): SyncResult {
        val device = body.deviceId.trim()
        if (device.isEmpty() || device.length > 80) {
            throw ServiceClientException.InvalidRequest("device_id must be 1 to 80 characters")
        }
        if (body.clientRevision < 0) {
            throw ServiceClientException.InvalidRequest("client_revision must be non-negative")
        }
        val headers = LinkedHashMap<String, String>()
        val known = body.knownStateHash
        if (!known.isNullOrEmpty()) headers["If-None-Match"] = "\"$known\""
        val response = transport.send(request("POST", profilePath(profileId, "/sync"), body = body.toJson(), headers = headers))
        if (response.statusCode == 304) {
            val hash = (response.header("ETag") ?: known ?: "").trim().trim('"')
            return SyncResult(
                stateHash = hash,
                unchanged = true,
                checkpoint = SyncCheckpoint(
                    profileId = profileId,
                    deviceId = device,
                    platform = body.platform.id,
                    clientRevision = body.clientRevision,
                    stateHash = hash,
                    lastSyncedAt = null,
                ),
                snapshot = null,
            )
        }
        ServiceJson.check(response, 200)
        return ServiceJson.decode(response.body, SyncResult::fromJson)
    }
}
