package com.glowpond.ui

import com.glowpond.core.SyncPhase
import com.glowpond.core.SyncStatus
import kotlin.math.max

/** Visual tone for the sync status indicator. */
enum class SyncStatusTone { CALM, ACTIVE, WAITING, ATTENTION }

/** Cozy, plain-language text for the sync status indicator. */
data class SyncStatusPresentation(
    val title: String,
    val detail: String,
    val tone: SyncStatusTone,
    val showsRetry: Boolean,
    val contentDescription: String,
) {
    companion object {
        fun make(status: SyncStatus, nowMs: Long): SyncStatusPresentation {
            val lastSynced = status.lastSyncedAtMs?.let { "Last synced ${relative(it, nowMs)}" } ?: "Not synced yet"
            var retry = false
            val title: String
            val detail: String
            val tone: SyncStatusTone
            when (val phase = status.phase) {
                SyncPhase.Idle -> when {
                    !status.isOnline -> {
                        title = "Saved on this device"
                        detail = "You're offline. $lastSynced."
                        tone = SyncStatusTone.WAITING
                    }
                    status.pendingCount > 0 -> {
                        title = waitingTitle(status.pendingCount)
                        detail = lastSynced
                        tone = SyncStatusTone.WAITING
                    }
                    else -> {
                        title = if (status.lastSyncedAtMs == null) "Saved on this device" else "Up to date"
                        detail = lastSynced
                        tone = SyncStatusTone.CALM
                    }
                }
                SyncPhase.Syncing -> {
                    title = "Settling your pond…"
                    detail = if (status.pendingCount > 0) waitingTitle(status.pendingCount) else lastSynced
                    tone = SyncStatusTone.ACTIVE
                }
                is SyncPhase.OfflineQueued -> {
                    title = waitingTitle(phase.count)
                    detail = "You're offline. Your changes are safe here. $lastSynced."
                    tone = SyncStatusTone.WAITING
                }
                SyncPhase.Conflict -> {
                    val n = status.rejectedCount
                    title = "Your pond needs a gentle look"
                    detail = if (n > 0) {
                        "$n ${if (n == 1) "change" else "changes"} couldn't be saved to the sanctuary."
                    } else {
                        "Some changes differ from the sanctuary."
                    }
                    tone = SyncStatusTone.ATTENTION
                }
                SyncPhase.Error -> {
                    title = "Sync will try again soon"
                    val retryAt = status.nextRetryAtMs
                    detail = if (retryAt != null) {
                        val seconds = Math.ceil(max(0L, retryAt - nowMs) / 1000.0).toLong()
                        if (seconds > 0) "Next try in ${seconds}s. $lastSynced." else "Ready to try again. $lastSynced."
                    } else {
                        lastSynced
                    }
                    tone = SyncStatusTone.ATTENTION
                    retry = true
                }
            }
            return SyncStatusPresentation(
                title = title,
                detail = detail,
                tone = tone,
                showsRetry = retry,
                contentDescription = "Sync status: $title. $detail",
            )
        }

        internal fun waitingTitle(count: Int): String =
            if (count == 1) "1 change waiting to sync" else "$count changes waiting to sync"

        internal fun relative(atMs: Long, nowMs: Long): String {
            val seconds = max(0L, nowMs - atMs) / 1000
            return when {
                seconds < 60 -> "just now"
                seconds < 3600 -> (seconds / 60).let { if (it == 1L) "1 minute ago" else "$it minutes ago" }
                seconds < 86_400 -> (seconds / 3600).let { if (it == 1L) "1 hour ago" else "$it hours ago" }
                else -> (seconds / 86_400).let { if (it == 1L) "yesterday" else "$it days ago" }
            }
        }
    }
}

/**
 * Plain view-model exposing the sync status indicator for Compose or Views.
 * The owning screen calls [refresh] after coordinator events and on a gentle timer.
 */
class SyncStatusViewModel(
    private val coordinator: com.glowpond.core.SyncStatusCoordinator,
) {
    var presentation: SyncStatusPresentation = SyncStatusPresentation.make(coordinator.status, System.currentTimeMillis())
        private set

    fun refresh(nowMs: Long = System.currentTimeMillis()): SyncStatusPresentation {
        presentation = SyncStatusPresentation.make(coordinator.status, nowMs)
        return presentation
    }

    /** Manual "Try now" from the indicator. */
    fun retryNow(nowMs: Long = System.currentTimeMillis()): SyncStatusPresentation {
        coordinator.synchronize(nowMs, manual = true)
        return refresh(nowMs)
    }

    fun setOnline(online: Boolean, nowMs: Long = System.currentTimeMillis()): SyncStatusPresentation {
        coordinator.setOnline(online)
        return refresh(nowMs)
    }
}
