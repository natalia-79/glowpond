package com.glowpond.core

import com.google.gson.JsonObject

/** Platform recorded on a sanctuary sync checkpoint. */
enum class SyncPlatform(val id: String) {
    WEB("web"),
    IOS("ios"),
    MACOS("macos"),
    ANDROID("android"),
}

/** Mood tags accepted by the reflection journal. */
enum class ReflectionMood(val id: String) {
    CALM("calm"),
    GROUNDED("grounded"),
    RESTED("rested"),
    GRATEFUL("grateful"),
    TENDER("tender"),
    QUIET("quiet"),
}

/** Comfort preferences as stored by the Sanctuary API. */
data class RemoteComfort(
    val profileId: Int? = null,
    val motion: MotionLevel,
    val theme: ColorPalette,
    val textDensity: TextDensity,
    val reduceMotionOverride: Boolean = false,
    val updatedAt: String? = null,
) {
    val settings: ComfortSettings
        get() = ComfortSettings(motion = motion, theme = theme, text = textDensity)

    companion object {
        fun fromJson(o: JsonObject): RemoteComfort = RemoteComfort(
            profileId = o.intOrNull("profile_id"),
            motion = enumById(MotionLevel.entries.toTypedArray(), o.stringOrNull("motion") ?: "gentle", "motion") { it.id },
            theme = enumById(ColorPalette.entries.toTypedArray(), o.stringOrNull("theme") ?: "mist", "theme") { it.id },
            textDensity = enumById(TextDensity.entries.toTypedArray(), o.stringOrNull("text_density") ?: "standard", "text_density") { it.id },
            reduceMotionOverride = o.bool("reduce_motion_override"),
            updatedAt = o.stringOrNull("updated_at"),
        )
    }
}

internal fun sceneFromJson(o: JsonObject, name: String, default: PondScene = PondScene.MIST): PondScene {
    val raw = o.stringOrNull(name) ?: return default
    return enumById(PondScene.entries.toTypedArray(), raw, name) { it.id }
}

/** A lotus session row returned by the Sanctuary API. */
data class RemoteLotusSession(
    val id: Int,
    val profileId: Int,
    val sessionDay: String,
    val intentionText: String,
    val targetMinutes: Int,
    val calmMs: Long,
    val completed: Boolean,
    val scene: PondScene,
    val createdAt: String? = null,
    val updatedAt: String? = null,
    val progressRatio: Double? = null,
    val lotusStage: String? = null,
) {
    companion object {
        fun fromJson(o: JsonObject): RemoteLotusSession = RemoteLotusSession(
            id = o.int("id"),
            profileId = o.int("profile_id"),
            sessionDay = o.string("session_day"),
            intentionText = o.stringOrNull("intention_text") ?: "",
            targetMinutes = o.intOrNull("target_minutes") ?: 5,
            calmMs = o.longOrNull("calm_ms") ?: 0L,
            completed = o.bool("completed"),
            scene = sceneFromJson(o, "scene"),
            createdAt = o.stringOrNull("created_at"),
            updatedAt = o.stringOrNull("updated_at"),
            progressRatio = o.doubleOrNull("progress_ratio"),
            lotusStage = o.stringOrNull("lotus_stage"),
        )
    }
}

/** A reflection journal note returned by the Sanctuary API. */
data class RemoteReflection(
    val id: Int,
    val profileId: Int,
    val sessionDay: String,
    val moodTag: String,
    val noteText: String,
    val createdAt: String? = null,
) {
    companion object {
        fun fromJson(o: JsonObject): RemoteReflection = RemoteReflection(
            id = o.int("id"),
            profileId = o.int("profile_id"),
            sessionDay = o.string("session_day"),
            moodTag = o.stringOrNull("mood_tag") ?: "calm",
            noteText = o.stringOrNull("note_text") ?: "",
            createdAt = o.stringOrNull("created_at"),
        )
    }
}

/** An ambient sound preset returned by the Sanctuary API. */
data class RemoteSoundPreset(
    val id: Int,
    val profileId: Int?,
    val name: String,
    val padVolume: Int,
    val waterVolume: Int,
    val chimeVolume: Int,
    val isDefault: Boolean,
) {
    companion object {
        fun fromJson(o: JsonObject): RemoteSoundPreset = RemoteSoundPreset(
            id = o.int("id"),
            profileId = o.intOrNull("profile_id"),
            name = o.stringOrNull("name") ?: "",
            padVolume = o.intOrNull("pad_volume") ?: 0,
            waterVolume = o.intOrNull("water_volume") ?: 0,
            chimeVolume = o.intOrNull("chime_volume") ?: 0,
            isDefault = o.bool("is_default"),
        )
    }
}

/** Sanctuary profile details. */
data class RemoteProfile(
    val id: Int,
    val displayName: String,
    val preferredScene: PondScene,
    val dailyTargetMinutes: Int,
    val daysVisited: Int,
    val lastVisitDay: String?,
    val welcomed: Boolean,
    val comfort: RemoteComfort?,
) {
    companion object {
        fun fromJson(o: JsonObject): RemoteProfile = RemoteProfile(
            id = o.int("id"),
            displayName = o.stringOrNull("display_name") ?: "",
            preferredScene = sceneFromJson(o, "preferred_scene"),
            dailyTargetMinutes = o.intOrNull("daily_target_minutes") ?: 5,
            daysVisited = o.intOrNull("days_visited") ?: 0,
            lastVisitDay = o.stringOrNull("last_visit_day"),
            welcomed = o.bool("welcomed"),
            comfort = o.objOrNull("comfort")?.let(RemoteComfort::fromJson),
        )
    }
}

/** Portable export document (`glowpond.sanctuary.v1`) returned by sync and export. */
data class SanctuaryExport(
    val schemaVersion: String,
    val profile: RemoteProfile,
    val sessions: List<RemoteLotusSession>,
    val reflections: List<RemoteReflection>,
    val soundPresets: List<RemoteSoundPreset>,
) {
    companion object {
        fun fromJson(o: JsonObject): SanctuaryExport = SanctuaryExport(
            schemaVersion = o.stringOrNull("schema_version") ?: "",
            profile = RemoteProfile.fromJson(
                o.objOrNull("profile") ?: throw ServiceClientException.Decoding("export is missing profile"),
            ),
            sessions = o.array("sessions").map(RemoteLotusSession::fromJson),
            reflections = o.array("reflections").map(RemoteReflection::fromJson),
            soundPresets = o.array("sound_presets").map(RemoteSoundPreset::fromJson),
        )
    }
}

/** Per-device sync checkpoint recorded by the Sanctuary API. */
data class SyncCheckpoint(
    val profileId: Int,
    val deviceId: String,
    val platform: String,
    val clientRevision: Int,
    val stateHash: String,
    val lastSyncedAt: String? = null,
) {
    companion object {
        fun fromJson(o: JsonObject): SyncCheckpoint = SyncCheckpoint(
            profileId = o.int("profile_id"),
            deviceId = o.stringOrNull("device_id") ?: "",
            platform = o.stringOrNull("platform") ?: "",
            clientRevision = o.intOrNull("client_revision") ?: 0,
            stateHash = o.stringOrNull("state_hash") ?: "",
            lastSyncedAt = o.stringOrNull("last_synced_at"),
        )
    }
}

/** Result of `POST /api/v1/profiles/{id}/sync`. */
data class SyncResult(
    val stateHash: String,
    val unchanged: Boolean,
    val checkpoint: SyncCheckpoint,
    val snapshot: SanctuaryExport?,
) {
    companion object {
        fun fromJson(o: JsonObject): SyncResult = SyncResult(
            stateHash = o.string("state_hash"),
            unchanged = o.bool("unchanged"),
            checkpoint = SyncCheckpoint.fromJson(
                o.objOrNull("checkpoint") ?: throw ServiceClientException.Decoding("sync result is missing checkpoint"),
            ),
            snapshot = o.objOrNull("snapshot")?.let(SanctuaryExport::fromJson),
        )
    }
}

/** Body for `POST /api/v1/profiles/{id}/sync`. */
data class SyncRequest(
    val deviceId: String,
    val platform: SyncPlatform = SyncPlatform.ANDROID,
    val clientRevision: Int = 0,
    val knownStateHash: String? = null,
) {
    fun toJson(): JsonObject = JsonObject().apply {
        addProperty("device_id", deviceId)
        addProperty("platform", platform.id)
        addProperty("client_revision", clientRevision)
        putIfNotNull("known_state_hash", knownStateHash)
    }
}

/** Body for `POST /api/v1/profiles/{id}/sessions`. Calm time is accumulated server-side. */
data class RecordCalmRequest(
    val sessionDay: String,
    val calmMsDelta: Long,
    val intentionText: String? = null,
    val targetMinutes: Int? = null,
    val scene: PondScene? = null,
) {
    fun toJson(): JsonObject = JsonObject().apply {
        addProperty("session_day", sessionDay)
        addProperty("calm_ms_delta", calmMsDelta)
        putIfNotNull("intention_text", intentionText)
        putIfNotNull("target_minutes", targetMinutes)
        putIfNotNull("scene", scene?.id)
    }

    companion object {
        fun fromJson(o: JsonObject): RecordCalmRequest = RecordCalmRequest(
            sessionDay = o.string("session_day"),
            calmMsDelta = o.longOrNull("calm_ms_delta") ?: 0L,
            intentionText = o.stringOrNull("intention_text"),
            targetMinutes = o.intOrNull("target_minutes"),
            scene = o.stringOrNull("scene")?.let { sceneFromJson(o, "scene") },
        )
    }
}

/** Body for `POST /api/v1/profiles/{id}/reflections`. */
data class AddReflectionRequest(
    val sessionDay: String,
    val moodTag: ReflectionMood = ReflectionMood.CALM,
    val noteText: String,
) {
    fun toJson(): JsonObject = JsonObject().apply {
        addProperty("session_day", sessionDay)
        addProperty("mood_tag", moodTag.id)
        addProperty("note_text", noteText)
    }

    companion object {
        fun fromJson(o: JsonObject): AddReflectionRequest = AddReflectionRequest(
            sessionDay = o.string("session_day"),
            moodTag = enumById(ReflectionMood.entries.toTypedArray(), o.stringOrNull("mood_tag") ?: "calm", "mood_tag") { it.id },
            noteText = o.stringOrNull("note_text") ?: "",
        )
    }
}

/** Body for `PUT /api/v1/profiles/{id}/comfort`. */
data class UpdateComfortRequest(
    val motion: MotionLevel? = null,
    val theme: ColorPalette? = null,
    val textDensity: TextDensity? = null,
    val reduceMotionOverride: Boolean? = null,
) {
    fun toJson(): JsonObject = JsonObject().apply {
        putIfNotNull("motion", motion?.id)
        putIfNotNull("theme", theme?.id)
        putIfNotNull("text_density", textDensity?.id)
        putIfNotNull("reduce_motion_override", reduceMotionOverride)
    }

    companion object {
        fun fromJson(o: JsonObject): UpdateComfortRequest = UpdateComfortRequest(
            motion = o.stringOrNull("motion")?.let { enumById(MotionLevel.entries.toTypedArray(), it, "motion") { m -> m.id } },
            theme = o.stringOrNull("theme")?.let { enumById(ColorPalette.entries.toTypedArray(), it, "theme") { t -> t.id } },
            textDensity = o.stringOrNull("text_density")?.let { enumById(TextDensity.entries.toTypedArray(), it, "text_density") { t -> t.id } },
            reduceMotionOverride = o.element("reduce_motion_override")?.asBoolean,
        )
    }
}
