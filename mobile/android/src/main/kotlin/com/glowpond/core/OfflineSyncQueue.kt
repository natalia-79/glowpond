package com.glowpond.core

import com.google.gson.JsonArray
import com.google.gson.JsonObject
import java.util.UUID

/** A sanctuary write captured while offline. */
sealed class PendingMutation {
    data class RecordCalm(val request: RecordCalmRequest) : PendingMutation()
    data class AddReflection(val request: AddReflectionRequest) : PendingMutation()
    data class UpdateComfort(val request: UpdateComfortRequest) : PendingMutation()
}

/** Queue entry with the server baseline observed when the write was captured. */
data class QueuedMutation(
    val id: String = UUID.randomUUID().toString(),
    val profileId: Int,
    val sequence: Int,
    val attempts: Int = 0,
    val mutation: PendingMutation,
    /** Calm milliseconds already stored server-side for the session day when enqueued. */
    val baselineCalmMs: Long? = null,
    /** Whether a previous delivery attempt failed after the request may have reached the server. */
    val deliveryUncertain: Boolean = false,
    /** Stable key sent as `Idempotency-Key` on every delivery attempt of this entry. */
    val idempotencyKey: String? = null,
) {
    /**
     * The idempotency key for this entry. Entries restored from storage written
     * before keys were recorded fall back to their stable entry id.
     */
    val effectiveIdempotencyKey: String
        get() = idempotencyKey?.takeIf { it.isNotEmpty() } ?: id
}

/** Outcome of flushing the offline queue. */
data class FlushReport(
    val delivered: Int = 0,
    val skippedAsAlreadyApplied: Int = 0,
    val rejected: List<QueuedMutation> = emptyList(),
    val remaining: Int = 0,
    val stoppedByConnectivity: Boolean = false,
)

/**
 * Durable, ordered queue of sanctuary writes made while offline.
 *
 * Entries are replayed in capture order. Calm-time writes are additive on the
 * server, so a retry after an uncertain delivery first checks whether the
 * server already holds the delta relative to the baseline captured at enqueue.
 * Each entry also carries a stable idempotency key that is sent with every
 * attempt, letting the server replay the original response instead of
 * applying a retried write twice.
 */
class OfflineSyncQueue(
    entries: List<QueuedMutation> = emptyList(),
    nextSequence: Int = 1,
    var maxAttempts: Int = 5,
) {
    private val items: MutableList<QueuedMutation> = entries.sortedBy { it.sequence }.toMutableList()
    var nextSequence: Int = maxOf(nextSequence, (entries.maxOfOrNull { it.sequence } ?: 0) + 1)
        private set

    val entries: List<QueuedMutation>
        get() = items.toList()

    val isEmpty: Boolean get() = items.isEmpty()
    val count: Int get() = items.size

    fun enqueue(
        profileId: Int,
        mutation: PendingMutation,
        baselineCalmMs: Long? = null,
        id: String = UUID.randomUUID().toString(),
        idempotencyKey: String? = null,
    ): QueuedMutation {
        // Comfort updates are idempotent: keep only the latest pending update per profile.
        if (mutation is PendingMutation.UpdateComfort) {
            items.removeAll { it.profileId == profileId && it.mutation is PendingMutation.UpdateComfort }
        }
        val entry = QueuedMutation(
            id = id,
            profileId = profileId,
            sequence = nextSequence,
            mutation = mutation,
            baselineCalmMs = baselineCalmMs,
            idempotencyKey = idempotencyKey ?: id,
        )
        nextSequence += 1
        items.add(entry)
        return entry
    }

    fun pendingCalmMs(profileId: Int, day: String): Long =
        items.sumOf { entry ->
            val mutation = entry.mutation
            if (entry.profileId == profileId && mutation is PendingMutation.RecordCalm && mutation.request.sessionDay == day) {
                mutation.request.calmMsDelta
            } else {
                0L
            }
        }

    fun hasPendingIntention(profileId: Int, day: String): Boolean = items.any { entry ->
        val mutation = entry.mutation
        entry.profileId == profileId && mutation is PendingMutation.RecordCalm &&
            mutation.request.sessionDay == day && !mutation.request.intentionText.isNullOrEmpty()
    }

    fun hasPendingComfort(profileId: Int): Boolean =
        items.any { it.profileId == profileId && it.mutation is PendingMutation.UpdateComfort }

    /** Serializes the queue as JSON for durable local storage. */
    fun encoded(): String {
        val root = JsonObject()
        val array = JsonArray()
        for (entry in items) {
            val o = JsonObject()
            o.addProperty("id", entry.id)
            o.addProperty("profile_id", entry.profileId)
            o.addProperty("sequence", entry.sequence)
            o.addProperty("attempts", entry.attempts)
            entry.baselineCalmMs?.let { o.addProperty("baseline_calm_ms", it) }
            o.addProperty("delivery_uncertain", entry.deliveryUncertain)
            entry.idempotencyKey?.let { o.addProperty("idempotency_key", it) }
            val m = when (val mutation = entry.mutation) {
                is PendingMutation.RecordCalm -> mutation.request.toJson().apply { addProperty("type", "record_calm") }
                is PendingMutation.AddReflection -> mutation.request.toJson().apply { addProperty("type", "add_reflection") }
                is PendingMutation.UpdateComfort -> mutation.request.toJson().apply { addProperty("type", "update_comfort") }
            }
            o.add("mutation", m)
            array.add(o)
        }
        root.add("entries", array)
        root.addProperty("next_sequence", nextSequence)
        root.addProperty("max_attempts", maxAttempts)
        return root.toString()
    }

    override fun equals(other: Any?): Boolean =
        other is OfflineSyncQueue && other.items == items && other.nextSequence == nextSequence && other.maxAttempts == maxAttempts

    override fun hashCode(): Int = (items.hashCode() * 31 + nextSequence) * 31 + maxAttempts

    override fun toString(): String = "OfflineSyncQueue(entries=$items, nextSequence=$nextSequence)"

    companion object {
        fun decode(json: String): OfflineSyncQueue = ServiceJson.decode(json) { root ->
            val entries = root.array("entries").map { o ->
                val m = o.objOrNull("mutation") ?: throw ServiceClientException.Decoding("queue entry is missing mutation")
                val mutation = when (val type = m.stringOrNull("type")) {
                    "record_calm" -> PendingMutation.RecordCalm(RecordCalmRequest.fromJson(m))
                    "add_reflection" -> PendingMutation.AddReflection(AddReflectionRequest.fromJson(m))
                    "update_comfort" -> PendingMutation.UpdateComfort(UpdateComfortRequest.fromJson(m))
                    else -> throw ServiceClientException.Decoding("unknown queued mutation type '${type ?: ""}'")
                }
                QueuedMutation(
                    id = o.string("id"),
                    profileId = o.int("profile_id"),
                    sequence = o.int("sequence"),
                    attempts = o.intOrNull("attempts") ?: 0,
                    mutation = mutation,
                    baselineCalmMs = o.longOrNull("baseline_calm_ms"),
                    deliveryUncertain = o.bool("delivery_uncertain"),
                    idempotencyKey = o.stringOrNull("idempotency_key"),
                )
            }
            OfflineSyncQueue(
                entries = entries,
                nextSequence = root.intOrNull("next_sequence") ?: 1,
                maxAttempts = root.intOrNull("max_attempts") ?: 5,
            )
        }

        internal fun isRetryable(error: Throwable): Boolean {
            if (error is ServiceClientException.HttpStatus) {
                // 409 means an earlier attempt with the same idempotency key is still
                // being processed; retrying later replays its stored response.
                return error.statusCode == 408 || error.statusCode == 409 || error.statusCode == 429 || error.statusCode >= 500
            }
            if (error is ServiceClientException.Decoding || error is ServiceClientException.InvalidRequest) return false
            return true
        }

        internal fun isUncertain(error: Throwable): Boolean {
            if (error is ServiceClientException.Transport) return true
            if (error is ServiceClientException.HttpStatus) return error.statusCode >= 500
            return false
        }
    }

    /** Replays queued writes in order. Stops at the first connectivity failure. */
    fun flush(client: SanctuarySyncClient): FlushReport {
        var delivered = 0
        var skipped = 0
        val rejected = mutableListOf<QueuedMutation>()
        var stopped = false
        while (items.isNotEmpty()) {
            val entry = items.first()
            try {
                if (alreadyApplied(entry, client)) {
                    items.removeAt(0)
                    skipped += 1
                    continue
                }
                deliver(entry, client)
                items.removeAt(0)
                delivered += 1
            } catch (error: RuntimeException) {
                if (isRetryable(error)) {
                    val updated = items[0].let {
                        it.copy(attempts = it.attempts + 1, deliveryUncertain = it.deliveryUncertain || isUncertain(error))
                    }
                    items[0] = updated
                    if (updated.attempts >= maxAttempts) {
                        rejected.add(items.removeAt(0))
                        continue
                    }
                    stopped = true
                    break
                }
                rejected.add(items.removeAt(0))
            }
        }
        return FlushReport(
            delivered = delivered,
            skippedAsAlreadyApplied = skipped,
            rejected = rejected,
            remaining = items.size,
            stoppedByConnectivity = stopped,
        )
    }

    private fun deliver(entry: QueuedMutation, client: SanctuarySyncClient) {
        val key = entry.effectiveIdempotencyKey
        when (val mutation = entry.mutation) {
            is PendingMutation.RecordCalm -> client.recordCalm(entry.profileId, mutation.request, idempotencyKey = key)
            is PendingMutation.AddReflection -> client.addReflection(entry.profileId, mutation.request, idempotencyKey = key)
            is PendingMutation.UpdateComfort -> client.updateComfort(entry.profileId, mutation.request, idempotencyKey = key)
        }
    }

    private fun alreadyApplied(entry: QueuedMutation, client: SanctuarySyncClient): Boolean {
        if (!entry.deliveryUncertain) return false
        return when (val mutation = entry.mutation) {
            is PendingMutation.RecordCalm -> {
                val request = mutation.request
                val baseline = entry.baselineCalmMs
                if (baseline == null || request.calmMsDelta <= 0) {
                    false
                } else {
                    val day = client.sessions(entry.profileId, limit = 90).firstOrNull { it.sessionDay == request.sessionDay }
                    day != null && day.calmMs >= minOf(LotusState.MAX_DAILY_MS, baseline + request.calmMsDelta)
                }
            }
            is PendingMutation.AddReflection -> {
                val request = mutation.request
                client.reflections(entry.profileId, limit = 100).any {
                    it.sessionDay == request.sessionDay &&
                        it.noteText == request.noteText.trim() &&
                        it.moodTag == request.moodTag.id
                }
            }
            is PendingMutation.UpdateComfort -> false
        }
    }
}
