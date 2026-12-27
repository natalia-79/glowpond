package com.glowpond.core

import com.google.gson.JsonObject
import java.net.URI

/**
 * Client for the GlowPond Ritual Stream service (default port 8091).
 *
 * Calls are synchronous; Android callers should invoke them off the main thread.
 */
class RitualStreamClient(
    val baseUrl: URI = DEFAULT_BASE_URL,
    private val transport: HTTPTransport = JdkHttpTransport(),
) {
    companion object {
        val DEFAULT_BASE_URL: URI = URI("http://127.0.0.1:8091")

        private fun sessionPath(id: String, suffix: String = ""): String {
            val trimmed = id.trim()
            if (trimmed.isEmpty() || trimmed.contains("/")) {
                throw ServiceClientException.InvalidRequest("session id is required")
            }
            return "/api/v1/sessions/${ServiceUrls.encodePathSegment(trimmed)}$suffix"
        }
    }

    private fun <T> send(
        method: String,
        path: String,
        query: List<Pair<String, String>> = emptyList(),
        body: JsonObject? = null,
        accept: String = "application/json",
        accepting: IntArray,
        decode: (HTTPResponse) -> T,
    ): T {
        val headers = LinkedHashMap<String, String>()
        headers["Accept"] = accept
        if (body != null) headers["Content-Type"] = "application/json"
        val response = transport.send(
            HTTPRequest(method, ServiceUrls.join(baseUrl, path, query), headers, body?.toString()),
        )
        ServiceJson.check(response, *accepting)
        return decode(response)
    }

    /** `GET /healthz` */
    fun isHealthy(): Boolean =
        transport.send(HTTPRequest("GET", ServiceUrls.join(baseUrl, "/healthz"), mapOf("Accept" to "application/json"))).statusCode == 200

    /** `GET /api/v1/presets` */
    fun presets(): List<BreathPreset> =
        send("GET", "/api/v1/presets", accepting = intArrayOf(200)) { response ->
            ServiceJson.decode(response.body) { o -> o.array("presets").map(BreathPreset::fromJson) }
        }

    /** `POST /api/v1/sessions` */
    fun startSession(preset: String, cycles: Int? = null): RitualSession {
        if (cycles != null && cycles !in 1..30) {
            throw ServiceClientException.InvalidRequest("cycles must be between 1 and 30")
        }
        val body = JsonObject().apply {
            addProperty("preset", preset)
            putIfNotNull("cycles", cycles)
        }
        return send("POST", "/api/v1/sessions", body = body, accepting = intArrayOf(200, 201)) { response ->
            ServiceJson.decode(response.body, RitualSession::fromJson)
        }
    }

    /** `GET /api/v1/sessions/{id}` */
    fun session(id: String): RitualSession =
        send("GET", sessionPath(id), accepting = intArrayOf(200)) { ServiceJson.decode(it.body, RitualSession::fromJson) }

    /** `POST /api/v1/sessions/{id}/complete` */
    fun completeSession(id: String): RitualSession =
        send("POST", sessionPath(id, "/complete"), accepting = intArrayOf(200)) { ServiceJson.decode(it.body, RitualSession::fromJson) }

    /**
     * `GET /api/v1/sessions/{id}/stream?max_events=N`.
     *
     * [maxEvents] asks the server to close the stream after N phase events, so the
     * response can be collected and decoded as a finite list.
     */
    fun collectStream(sessionId: String, maxEvents: Int): List<RitualStreamEvent> {
        if (maxEvents < 1) throw ServiceClientException.InvalidRequest("max_events must be at least 1")
        return send(
            "GET",
            sessionPath(sessionId, "/stream"),
            query = listOf("max_events" to maxEvents.toString()),
            accept = "text/event-stream",
            accepting = intArrayOf(200),
        ) { response ->
            SSEParser.parse(response.body).map(RitualStreamEvent::decode)
        }
    }

    /** `POST /api/v1/schedules/evaluate` */
    fun evaluateSchedule(body: ScheduleEvaluationRequest): ScheduleDecision =
        send("POST", "/api/v1/schedules/evaluate", body = body.toJson(), accepting = intArrayOf(200)) { response ->
            ServiceJson.decode(response.body, ScheduleDecision::fromJson)
        }
}
