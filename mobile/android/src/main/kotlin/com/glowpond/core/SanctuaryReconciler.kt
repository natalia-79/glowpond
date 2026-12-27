package com.glowpond.core

import kotlin.math.max
import kotlin.math.min

/** Field-level notes describing how a local lotus state was reconciled. */
data class ReconciliationOutcome(
    val lotus: LotusState,
    val comfort: ComfortSettings,
    val calmTimeMergedFromServer: Boolean,
    val intentionSource: IntentionSource,
    val comfortSource: ComfortSource,
) {
    enum class IntentionSource { LOCAL, SERVER }

    enum class ComfortSource { LOCAL_PENDING, SERVER, LOCAL }
}

/**
 * Merges local companion state with a Sanctuary API export snapshot.
 *
 * Rules:
 * - Calm time for the same day takes the larger value, then adds calm writes still
 *   waiting in the offline queue, capped at 24 hours. Calm time never goes backwards.
 * - Days visited takes the larger value, so a break or stale device never resets progress.
 * - The intention prefers a queued local edit; otherwise a non-empty server intention
 *   for the day wins, falling back to the local intention.
 * - Comfort adopts the server copy unless a local comfort update is still queued.
 */
object SanctuaryReconciler {
    fun reconcile(
        local: LotusState,
        localComfort: ComfortSettings,
        remote: SanctuaryExport,
        pending: OfflineSyncQueue = OfflineSyncQueue(),
        day: String,
    ): ReconciliationOutcome {
        var merged = local
        val profileId = remote.profile.id
        val remoteDay = remote.sessions.firstOrNull { it.sessionDay == day }

        val remoteCalm = remoteDay?.calmMs ?: 0L
        val localCalm = if (local.day == day) local.todayMs else 0L
        val pendingCalm = pending.pendingCalmMs(profileId, day)
        var calm = max(localCalm, remoteCalm)
        // Local calm already includes queued deltas when the companion records offline,
        // so only add pending time that is not yet reflected locally.
        if (localCalm < remoteCalm + pendingCalm && pendingCalm > 0 && localCalm <= remoteCalm) {
            calm = remoteCalm + pendingCalm
        }
        merged = merged.copy(day = day, todayMs = min(LotusState.MAX_DAILY_MS, max(0L, calm)))

        if (remoteDay != null) {
            merged = merged.copy(
                target = if (remoteDay.targetMinutes in LotusState.VALID_TARGETS) remoteDay.targetMinutes else merged.target,
                scene = remoteDay.scene,
            )
        } else if (remote.profile.dailyTargetMinutes in LotusState.VALID_TARGETS && local.daysVisited == 0) {
            merged = merged.copy(
                target = remote.profile.dailyTargetMinutes,
                scene = remote.profile.preferredScene,
            )
        }

        merged = merged.copy(
            daysVisited = max(local.daysVisited, remote.profile.daysVisited),
            lastVisit = merged.lastVisit ?: remote.profile.lastVisitDay,
            welcomed = local.welcomed || remote.profile.welcomed,
        )

        var intentionSource = ReconciliationOutcome.IntentionSource.LOCAL
        val serverIntention = remoteDay?.intentionText
        if (!pending.hasPendingIntention(profileId, day) && !serverIntention.isNullOrEmpty()) {
            merged = merged.copy(intention = serverIntention.take(LotusState.MAX_INTENTION_LENGTH))
            intentionSource = ReconciliationOutcome.IntentionSource.SERVER
        }

        merged = if (merged.todayMs >= merged.targetMs && merged.targetMs > 0) {
            merged.copy(completedDay = day)
        } else if (merged.completedDay == day) {
            merged.copy(completedDay = null)
        } else {
            merged
        }

        var comfort = localComfort
        var comfortSource = ReconciliationOutcome.ComfortSource.LOCAL
        val remoteComfort = remote.profile.comfort
        if (pending.hasPendingComfort(profileId)) {
            comfortSource = ReconciliationOutcome.ComfortSource.LOCAL_PENDING
        } else if (remoteComfort != null) {
            comfort = remoteComfort.settings
            if (remoteComfort.reduceMotionOverride) {
                comfort = comfort.copy(motion = MotionLevel.STILL)
            }
            comfortSource = ReconciliationOutcome.ComfortSource.SERVER
        }

        return ReconciliationOutcome(
            lotus = merged,
            comfort = comfort,
            calmTimeMergedFromServer = remoteCalm > localCalm,
            intentionSource = intentionSource,
            comfortSource = comfortSource,
        )
    }
}
