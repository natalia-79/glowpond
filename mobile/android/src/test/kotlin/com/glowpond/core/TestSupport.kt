package com.glowpond.core

import com.google.gson.JsonObject
import com.google.gson.JsonParser

/** Scripted transport that records requests and replays handler responses. */
class StubTransport(var handler: (HTTPRequest) -> HTTPResponse) : HTTPTransport {
    val requests = mutableListOf<HTTPRequest>()

    override fun send(request: HTTPRequest): HTTPResponse {
        requests.add(request)
        return handler(request)
    }
}

fun jsonResponse(status: Int, json: String, headers: Map<String, String> = emptyMap()): HTTPResponse =
    HTTPResponse(statusCode = status, headers = headers, body = json)

fun bodyJson(request: HTTPRequest): JsonObject =
    request.body?.let { JsonParser.parseString(it).asJsonObject } ?: JsonObject()

const val SESSION_JSON = """
{"id":1,"profile_id":1,"session_day":"2026-12-26","intention_text":"Slow down","target_minutes":5,"calm_ms":120000,"completed":false,"scene":"dawn","created_at":"2026-12-26T10:00:00Z","updated_at":"2026-12-26T10:05:00Z","progress_ratio":0.4,"lotus_stage":"Unfurling"}
"""

const val EXPORT_JSON = """
{"schema_version":"glowpond.sanctuary.v1",
 "profile":{"id":1,"display_name":"Natalia","preferred_scene":"dawn","daily_target_minutes":5,"days_visited":4,"last_visit_day":"2026-12-26","welcomed":true,
   "comfort":{"motion":"gentle","theme":"paper","text_density":"spacious","reduce_motion_override":false,"updated_at":"2026-12-26T10:00:00Z"},
   "intentions":[],"summary":null,"latest_progress":null},
 "sessions":[SESSION_PLACEHOLDER],
 "reflections":[{"id":3,"profile_id":1,"session_day":"2026-12-26","mood_tag":"grateful","note_text":"Warm tea","created_at":"2026-12-26T10:06:00Z"}],
 "sound_presets":[{"id":1,"profile_id":null,"name":"Still Water","pad_volume":40,"water_volume":30,"chime_volume":20,"is_default":true}]}
"""

val exportJson: String get() = EXPORT_JSON.replace("SESSION_PLACEHOLDER", SESSION_JSON.trim())
