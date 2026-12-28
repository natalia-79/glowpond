package com.glowpond.core

import java.util.UUID
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/** Visible phase of sanctuary sync on a companion device. */
sealed class SyncPhase {
    object Idle : SyncPhase()
    object Syncing : SyncPhase()

    /** Writes are waiting because the device is offline. */
    data class OfflineQueued(val count: Int) : SyncPhase()

    /** Some local writes were rejected and need a gentle review. */
    object Conflict : SyncPhase()

    /** A sync attempt failed while online; the next automatic retry waits for backoff. */
    object Error : SyncPhase()
}

/** Snapshot of everything the sync status indicator needs to render. Times are epoch milliseconds. */
data class SyncStatus(
    val phase: SyncPhase = SyncPhase.Idle,
    val isOnline: Boolean = true,
    val pendingCount: Int = 0,
    val lastSyncedAtMs: Long? = null,
    val consecutiveFailures: Int = 0,
    /** Earliest time an automatic retry is allowed after a failure. */
    val nextRetryAtMs: Long? = null,
    val lastError: String? = null,
    /** Writes rejected by the server since the last resolved conflict. */
    val rejectedCount: Int = 0,
)

/** Exponential backoff for automatic sync retries. */
data class SyncBackoffPolicy(
    val baseDelayMs: Long = 2_000,
    val multiplier: Double = 2.0,
    val maxDelayMs: Long = 120_000,
) {
    init {
        require(baseDelayMs >= 0) { "baseDelayMs must be non-negative" }
    }

    /** Delay before the retry that follows the given number of consecutive failures. */
    fun delayMs(afterFailures: Int): Long {
        if (afterFailures <= 0) return 0
        val exponent = min(afterFailures - 1, 30)
        val raw = baseDelayMs.toDouble() * max(1.0, multiplier).pow(exponent)
        val cap = max(baseDelayMs, maxDelayMs)
        return if (raw >= cap.toDouble()) cap else raw.toLong()
    }
}

/** Events that move the sync status state machine. */
sealed class SyncStatusEvent {
    data class ConnectivityChanged(val online: Boolean, val pendingCount: Int) : SyncStatusEvent()
    data class PendingChanged(val pendingCount: Int) : SyncStatusEvent()
    object SyncStarted : SyncStatusEvent()
    data class SyncSucceeded(val atMs: Long, val pendingCount: Int) : SyncStatusEvent()
    data class SyncFailed(val message: String, val atMs: Long, val pendingCount: Int) : SyncStatusEvent()
    data class ConflictDetected(val rejectedCount: Int, val pendingCount: Int) : SyncStatusEvent()
    data class ConflictResolved(val pendingCount: Int) : SyncStatusEvent()
}

/**
 * Pure transitions for the sync status state machine.
 *
 * Priority while nothing is running: conflict stays until resolved, then
 * offline with queued writes shows as offline-queued, then an unresolved
 * failure shows as error, otherwise idle.
 */
object SyncStatusReducer {
    fun reduce(
        status: SyncStatus,
        event: SyncStatusEvent,
        backoff: SyncBackoffPolicy = SyncBackoffPolicy(),
    ): SyncStatus = when (event) {
        is SyncStatusEvent.ConnectivityChanged -> {
            val next = status.copy(isOnline = event.online, pendingCount = max(0, event.pendingCount))
            if (next.phase != SyncPhase.Syncing) next.copy(phase = restingPhase(next)) else next
        }
        is SyncStatusEvent.PendingChanged -> {
            val next = status.copy(pendingCount = max(0, event.pendingCount))
            if (next.phase != SyncPhase.Syncing) next.copy(phase = restingPhase(next)) else next
        }
        SyncStatusEvent.SyncStarted ->
            if (status.phase != SyncPhase.Conflict) status.copy(phase = SyncPhase.Syncing) else status
        is SyncStatusEvent.SyncSucceeded -> {
            val next = status.copy(
                pendingCount = max(0, event.pendingCount),
                lastSyncedAtMs = event.atMs,
                consecutiveFailures = 0,
                nextRetryAtMs = null,
                lastError = null,
            )
            next.copy(phase = restingPhase(next))
        }
        is SyncStatusEvent.SyncFailed -> {
            val failures = status.consecutiveFailures + 1
            val next = status.copy(
                pendingCount = max(0, event.pendingCount),
                consecutiveFailures = failures,
                lastError = event.message,
                nextRetryAtMs = event.atMs + backoff.delayMs(failures),
            )
            if (status.phase == SyncPhase.Conflict) next else next.copy(phase = restingPhase(next))
        }
        is SyncStatusEvent.ConflictDetected -> status.copy(
            pendingCount = max(0, event.pendingCount),
            rejectedCount = status.rejectedCount + max(0, event.rejectedCount),
            phase = SyncPhase.Conflict,
        )
        is SyncStatusEvent.ConflictResolved -> {
            val next = status.copy(
                pendingCount = max(0, event.pendingCount),
                rejectedCount = 0,
                phase = if (status.phase == SyncPhase.Conflict) SyncPhase.Idle else status.phase,
            )
            next.copy(phase = restingPhase(next))
        }
    }

    /** Phase to show when no sync is in flight. */
    fun restingPhase(status: SyncStatus): SyncPhase = when {
        status.phase == SyncPhase.Conflict -> SyncPhase.Conflict
        !status.isOnline && status.pendingCount > 0 -> SyncPhase.OfflineQueued(status.pendingCount)
        status.consecutiveFailures > 0 && status.nextRetryAtMs != null -> SyncPhase.Error
        else -> SyncPhase.Idle
    }

    /**
     * Whether a sync may start now. Conflicts must be resolved first, and
     * automatic attempts respect connectivity and the backoff window.
     */
    fun canStartSync(status: SyncStatus, nowMs: Long, manual: Boolean): Boolean {
        if (status.phase == SyncPhase.Syncing || status.phase == SyncPhase.Conflict) return false
        if (manual) return true
        if (!status.isOnline) return false
        val retryAt = status.nextRetryAtMs
        if (status.phase == SyncPhase.Error && retryAt != null && nowMs < retryAt) return false
        return true
    }
}

/**
 * Coordinates the offline queue with the Sanctuary API and keeps a
 * user-facing sync status up to date.
 *
 * Writes are queued locally and delivered with their stable idempotency keys,
 * so retries after a failure never apply a write twice. Failures while online
 * schedule exponential backoff; going offline parks queued writes until
 * connectivity returns. Calls are synchronous and should run off the main thread.
 */
class SyncStatusCoordinator(
    val profileId: Int,
    private val client: SanctuarySyncClient,
    val queue: OfflineSyncQueue = OfflineSyncQueue(),
    val backoff: SyncBackoffPolicy = SyncBackoffPolicy(),
    isOnline: Boolean = true,
    lastSyncedAtMs: Long? = null,
) {
    var status: SyncStatus
        private set

    init {
        val initial = SyncStatus(isOnline = isOnline, pendingCount = queue.count, lastSyncedAtMs = lastSyncedAtMs)
        status = initial.copy(phase = SyncStatusReducer.restingPhase(initial))
    }

    private fun apply(event: SyncStatusEvent) {
        status = SyncStatusReducer.reduce(status, event, backoff)
    }

    /** Records a local write for later delivery. */
    fun enqueue(
        mutation: PendingMutation,
        baselineCalmMs: Long? = null,
        id: String = UUID.randomUUID().toString(),
    ): QueuedMutation {
        val entry = queue.enqueue(profileId, mutation, baselineCalmMs = baselineCalmMs, id = id)
        apply(SyncStatusEvent.PendingChanged(queue.count))
        return entry
    }

    /** Updates connectivity. Coming back online clears the offline-queued phase. */
    fun setOnline(online: Boolean) {
        apply(SyncStatusEvent.ConnectivityChanged(online, queue.count))
    }

    /** Marks that local and server state diverged and needs review. */
    fun noteConflict() {
        apply(SyncStatusEvent.ConflictDetected(0, queue.count))
    }

    /** Clears a conflict after the user or reconciler has settled it. */
    fun resolveConflict() {
        apply(SyncStatusEvent.ConflictResolved(queue.count))
    }

    /** Milliseconds until the next automatic retry is allowed, or null when none is scheduled. */
    fun millisUntilRetry(nowMs: Long): Long? {
        val retryAt = status.nextRetryAtMs
        if (status.phase != SyncPhase.Error || retryAt == null) return null
        return max(0L, retryAt - nowMs)
    }

    /**
     * Flushes queued writes when allowed and refreshes the status.
     *
     * A manual sync runs even inside a backoff window, but never while offline
     * or while a conflict is waiting to be resolved.
     */
    fun synchronize(nowMs: Long = System.currentTimeMillis(), manual: Boolean = false): SyncStatus {
        // Without connectivity there is nothing to deliver; keep queued writes parked.
        if (!status.isOnline || !SyncStatusReducer.canStartSync(status, nowMs, manual)) {
            if (!status.isOnline && status.phase != SyncPhase.Syncing) {
                apply(SyncStatusEvent.PendingChanged(queue.count))
            }
            return status
        }
        apply(SyncStatusEvent.SyncStarted)
        val report = queue.flush(client)
        val pending = queue.count
        if (report.rejected.isNotEmpty()) {
            apply(SyncStatusEvent.ConflictDetected(report.rejected.size, pending))
            if (report.stoppedByConnectivity) {
                apply(SyncStatusEvent.SyncFailed("Connection lost while syncing", nowMs, pending))
            }
        } else if (report.stoppedByConnectivity) {
            apply(SyncStatusEvent.SyncFailed("Connection lost while syncing", nowMs, pending))
        } else {
            apply(SyncStatusEvent.SyncSucceeded(nowMs, pending))
        }
        return status
    }
}
