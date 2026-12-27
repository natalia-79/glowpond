import Foundation

/// Field-level notes describing how a local lotus state was reconciled.
public struct ReconciliationOutcome: Equatable, Sendable {
    public var lotus: LotusGoal
    public var comfort: ComfortSettings
    public var calmTimeMergedFromServer: Bool
    public var intentionSource: IntentionSource
    public var comfortSource: ComfortSource

    public enum IntentionSource: String, Equatable, Sendable {
        case local
        case server
    }

    public enum ComfortSource: String, Equatable, Sendable {
        case localPending
        case server
        case local
    }
}

/// Merges local companion state with a Sanctuary API export snapshot.
///
/// Rules:
/// - Calm time for the same day takes the larger value, then adds calm writes still
///   waiting in the offline queue, capped at 24 hours. Calm time never goes backwards.
/// - Days visited takes the larger value, so a break or stale device never resets progress.
/// - The intention prefers a queued local edit; otherwise a non-empty server intention
///   for the day wins, falling back to the local intention.
/// - Comfort adopts the server copy unless a local comfort update is still queued.
public enum SanctuaryReconciler {
    public static func reconcile(
        local: LotusGoal,
        localComfort: ComfortSettings,
        remote: SanctuaryExport,
        pending: OfflineSyncQueue = OfflineSyncQueue(),
        day: String
    ) -> ReconciliationOutcome {
        var merged = local
        let profileId = remote.profile.id
        let remoteDay = remote.sessions.first { $0.sessionDay == day }

        let remoteCalm = remoteDay?.calmMs ?? 0
        let localCalm = local.day == day ? local.todayMs : 0
        let pendingCalm = pending.pendingCalmMs(profileId: profileId, day: day)
        var calm = max(localCalm, remoteCalm)
        // Local calm already includes queued deltas when the companion records offline,
        // so only add pending time that is not yet reflected locally.
        if localCalm < remoteCalm + pendingCalm && pendingCalm > 0 && localCalm <= remoteCalm {
            calm = remoteCalm + pendingCalm
        }
        merged.day = day
        merged.todayMs = min(LotusGoal.maxDailyMilliseconds, max(0, calm))

        if let remoteDay {
            merged.target = LotusGoal.validTargets.contains(remoteDay.targetMinutes) ? remoteDay.targetMinutes : merged.target
            merged.scene = remoteDay.scene
        } else if LotusGoal.validTargets.contains(remote.profile.dailyTargetMinutes) && local.daysVisited == 0 {
            merged.target = remote.profile.dailyTargetMinutes
            merged.scene = remote.profile.preferredScene
        }

        merged.daysVisited = max(local.daysVisited, remote.profile.daysVisited)
        if merged.lastVisit == nil {
            merged.lastVisit = remote.profile.lastVisitDay
        }
        merged.welcomed = local.welcomed || remote.profile.welcomed

        let hasPendingIntention = pending.entries.contains { entry in
            guard entry.profileId == profileId, case .recordCalm(let req) = entry.mutation else { return false }
            return req.sessionDay == day && !(req.intentionText ?? "").isEmpty
        }
        var intentionSource: ReconciliationOutcome.IntentionSource = .local
        if !hasPendingIntention, let serverIntention = remoteDay?.intentionText, !serverIntention.isEmpty {
            merged.intention = String(serverIntention.prefix(LotusGoal.maxIntentionLength))
            intentionSource = .server
        }

        if merged.todayMs >= merged.targetMs && merged.targetMs > 0 {
            merged.completedDay = day
        } else if merged.completedDay == day {
            merged.completedDay = nil
        }

        let pendingComfort = pending.entries.contains { entry in
            guard entry.profileId == profileId else { return false }
            if case .updateComfort = entry.mutation { return true }
            return false
        }
        var comfort = localComfort
        var comfortSource: ReconciliationOutcome.ComfortSource = .local
        if pendingComfort {
            comfortSource = .localPending
        } else if let remoteComfort = remote.profile.comfort {
            comfort = remoteComfort.settings
            if remoteComfort.reduceMotionOverride {
                comfort.motion = .still
            }
            comfortSource = .server
        }

        return ReconciliationOutcome(
            lotus: merged,
            comfort: comfort,
            calmTimeMergedFromServer: remoteCalm > localCalm,
            intentionSource: intentionSource,
            comfortSource: comfortSource
        )
    }
}

