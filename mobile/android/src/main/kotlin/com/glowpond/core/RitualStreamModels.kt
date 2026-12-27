package com.glowpond.core

import com.google.gson.JsonObject

/** One step of a ritual-stream breath cadence. */
enum class CadencePhase(val id: String, val label: String) {
    INHALE("inhale", "Breathe in slowly"),
    HOLD("hold", "Hold gently"),
    EXHALE("exhale", "Breathe out slowly"),
    REST("rest", "Rest softly");

    companion object {
        fun fromId(id: String?): CadencePhase? = entries.firstOrNull { it.id == id }
    }
}

/** Breath preset served by ritual-stream `GET /api/v1/presets`. */
data class BreathPreset(
    val slug: String,
    val name: String,
    val inhaleSeconds: Int,
    val holdSeconds: Int = 0,
    val exhaleSeconds: Int,
    val restSeconds: Int = 0,
    val cycles: Int = 4,
    val description: String = "",
    val isDefault: Boolean = false,
    val cycleSeconds: Int? = null,
    val totalSeconds: Int? = null,
) {
    /** Mirrors ritual-stream preset validation bounds. */
    val isValid: Boolean
        get() = slug.isNotBlank() && name.isNotBlank() &&
            inhaleSeconds in 1..30 && exhaleSeconds in 1..30 &&
            holdSeconds in 0..30 && restSeconds in 0..30 &&
            cycles in 1..30

    val cycleDurationSeconds: Int
        get() = inhaleSeconds + holdSeconds + exhaleSeconds + restSeconds

    fun sessionDurationSeconds(planned: Int? = null): Int {
        val count = if (planned != null && planned > 0) planned else cycles
        return cycleDurationSeconds * count
    }

    companion object {
        /** Built-in presets matching ritual-stream and migration 003. */
        val builtIn: List<BreathPreset> = listOf(
            BreathPreset(
                slug = "lotus-4-4-6", name = "Lotus Breath", inhaleSeconds = 4, holdSeconds = 4, exhaleSeconds = 6, cycles = 4,
                description = "Breathe in for 4, hold gently for 4, and breathe out slowly for 6.", isDefault = true,
            ),
            BreathPreset(
                slug = "box-4-4-4-4", name = "Box Breath", inhaleSeconds = 4, holdSeconds = 4, exhaleSeconds = 4, restSeconds = 4, cycles = 4,
                description = "Even box cadence: inhale, hold, exhale, and rest for 4 seconds each.",
            ),
            BreathPreset(
                slug = "evening-4-7-8", name = "Evening Unwind", inhaleSeconds = 4, holdSeconds = 7, exhaleSeconds = 8, cycles = 4,
                description = "A slower evening rhythm: inhale for 4, hold for 7, exhale for 8.",
            ),
            BreathPreset(
                slug = "soft-ripple-5-5", name = "Soft Ripple", inhaleSeconds = 5, exhaleSeconds = 5, cycles = 6,
                description = "Equal inhale and exhale of 5 seconds, like a slow ripple across the pond.",
            ),
        )

        fun fromJson(o: JsonObject): BreathPreset = BreathPreset(
            slug = o.string("slug"),
            name = o.stringOrNull("name") ?: "",
            inhaleSeconds = o.intOrNull("inhale_seconds") ?: 0,
            holdSeconds = o.intOrNull("hold_seconds") ?: 0,
            exhaleSeconds = o.intOrNull("exhale_seconds") ?: 0,
            restSeconds = o.intOrNull("rest_seconds") ?: 0,
            cycles = o.intOrNull("cycles") ?: 4,
            description = o.stringOrNull("description") ?: "",
            isDefault = o.bool("default"),
            cycleSeconds = o.intOrNull("cycle_seconds"),
            totalSeconds = o.intOrNull("total_seconds"),
        )
    }
}

/** Cadence position at a whole elapsed second, matching ritual-stream `PhaseWindow`. */
data class PhaseWindow(
    val phase: CadencePhase?,
    val cycle: Int,
    val cycles: Int,
    val phaseElapsedSeconds: Int = 0,
    val phaseRemainingSeconds: Int = 0,
    val phaseDurationSeconds: Int = 0,
    val elapsedSeconds: Int,
    val complete: Boolean,
) {
    companion object {
        fun fromJson(o: JsonObject): PhaseWindow {
            // ritual-stream encodes an empty phase string once the session is complete.
            val raw = o.stringOrNull("phase")
            val phase = if (raw.isNullOrEmpty()) {
                null
            } else {
                CadencePhase.fromId(raw) ?: throw ServiceClientException.Decoding("unknown phase '$raw'")
            }
            return PhaseWindow(
                phase = phase,
                cycle = o.intOrNull("cycle") ?: 0,
                cycles = o.intOrNull("cycles") ?: 0,
                phaseElapsedSeconds = o.intOrNull("phase_elapsed_seconds") ?: 0,
                phaseRemainingSeconds = o.intOrNull("phase_remaining_seconds") ?: 0,
                phaseDurationSeconds = o.intOrNull("phase_duration_seconds") ?: 0,
                elapsedSeconds = o.intOrNull("elapsed_seconds") ?: 0,
                complete = o.bool("complete"),
            )
        }
    }
}

/** Breath session returned by ritual-stream. */
data class RitualSession(
    val id: String,
    val preset: String,
    val status: String,
    val cycles: Int,
    val cycleSeconds: Int,
    val plannedSeconds: Int,
    val mindfulSeconds: Int,
    val startedAt: String,
    val completedAt: String? = null,
) {
    companion object {
        fun fromJson(o: JsonObject): RitualSession = RitualSession(
            id = o.string("id"),
            preset = o.stringOrNull("preset") ?: "",
            status = o.stringOrNull("status") ?: "",
            cycles = o.intOrNull("cycles") ?: 0,
            cycleSeconds = o.intOrNull("cycle_seconds") ?: 0,
            plannedSeconds = o.intOrNull("planned_seconds") ?: 0,
            mindfulSeconds = o.intOrNull("mindful_seconds") ?: 0,
            startedAt = o.stringOrNull("started_at") ?: "",
            completedAt = o.stringOrNull("completed_at"),
        )
    }
}

/** A `phase` event from the ritual-stream SSE endpoint. */
data class RitualPhaseEvent(
    val sessionId: String,
    val preset: String,
    val window: PhaseWindow,
) {
    companion object {
        fun fromJson(o: JsonObject): RitualPhaseEvent = RitualPhaseEvent(
            sessionId = o.stringOrNull("session_id") ?: "",
            preset = o.stringOrNull("preset") ?: "",
            window = PhaseWindow.fromJson(o),
        )
    }
}

/** The final `complete` event from the ritual-stream SSE endpoint. */
data class RitualCompleteEvent(
    val sessionId: String,
    val preset: String,
    val status: String,
    val mindfulSeconds: Int,
    val cycles: Int,
) {
    companion object {
        fun fromJson(o: JsonObject): RitualCompleteEvent = RitualCompleteEvent(
            sessionId = o.stringOrNull("session_id") ?: "",
            preset = o.stringOrNull("preset") ?: "",
            status = o.stringOrNull("status") ?: "",
            mindfulSeconds = o.intOrNull("mindful_seconds") ?: 0,
            cycles = o.intOrNull("cycles") ?: 0,
        )
    }
}

/** Body for `POST /api/v1/schedules/evaluate`. */
data class ScheduleEvaluationRequest(
    val at: String? = null,
    val timezone: String = "UTC",
    val quietHoursStart: String = "22:00",
    val quietHoursEnd: String = "07:00",
    val ritualTime: String = "08:00",
    val enabled: Boolean = true,
) {
    fun toJson(): JsonObject = JsonObject().apply {
        putIfNotNull("at", at)
        addProperty("timezone", timezone)
        addProperty("quiet_hours_start", quietHoursStart)
        addProperty("quiet_hours_end", quietHoursEnd)
        addProperty("ritual_time", ritualTime)
        addProperty("enabled", enabled)
    }
}

/** Decision returned by ritual-stream schedule evaluation. */
data class ScheduleDecision(
    val shouldNotify: Boolean,
    val inQuietHours: Boolean,
    val nextWindowUtc: String,
    val localTime: String,
    val timezone: String,
    val enabled: Boolean,
) {
    companion object {
        fun fromJson(o: JsonObject): ScheduleDecision = ScheduleDecision(
            shouldNotify = o.bool("should_notify"),
            inQuietHours = o.bool("in_quiet_hours"),
            nextWindowUtc = o.stringOrNull("next_window_utc") ?: "",
            localTime = o.stringOrNull("local_time") ?: "",
            timezone = o.stringOrNull("timezone") ?: "",
            enabled = o.bool("enabled"),
        )
    }
}
