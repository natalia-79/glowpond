import Foundation

/// Visible phase of sanctuary sync on a companion device.
public enum SyncPhase: Equatable, Sendable {
    case idle
    case syncing
    /// Writes are waiting because the device is offline.
    case offlineQueued(Int)
    /// Some local writes were rejected and need a gentle review.
    case conflict
    /// A sync attempt failed while online; the next automatic retry waits for backoff.
    case error
}

/// Snapshot of everything the sync status indicator needs to render.
public struct SyncStatus: Equatable, Sendable {
    public var phase: SyncPhase
    public var isOnline: Bool
    public var pendingCount: Int
    public var lastSyncedAt: Date?
    public var consecutiveFailures: Int
    /// Earliest time an automatic retry is allowed after a failure.
    public var nextRetryAt: Date?
    public var lastError: String?
    /// Writes rejected by the server since the last resolved conflict.
    public var rejectedCount: Int

    public init(
        phase: SyncPhase = .idle,
        isOnline: Bool = true,
        pendingCount: Int = 0,
        lastSyncedAt: Date? = nil,
        consecutiveFailures: Int = 0,
        nextRetryAt: Date? = nil,
        lastError: String? = nil,
        rejectedCount: Int = 0
    ) {
        self.phase = phase
        self.isOnline = isOnline
        self.pendingCount = pendingCount
        self.lastSyncedAt = lastSyncedAt
        self.consecutiveFailures = consecutiveFailures
        self.nextRetryAt = nextRetryAt
        self.lastError = lastError
        self.rejectedCount = rejectedCount
    }
}

/// Exponential backoff for automatic sync retries.
public struct SyncBackoffPolicy: Equatable, Sendable {
    public var baseDelay: TimeInterval
    public var multiplier: Double
    public var maxDelay: TimeInterval

    public init(baseDelay: TimeInterval = 2, multiplier: Double = 2, maxDelay: TimeInterval = 120) {
        self.baseDelay = max(0, baseDelay)
        self.multiplier = max(1, multiplier)
        self.maxDelay = max(self.baseDelay, maxDelay)
    }

    /// Delay before the retry that follows the given number of consecutive failures.
    public func delay(afterFailures failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        let exponent = Double(min(failures - 1, 30))
        return min(maxDelay, baseDelay * pow(multiplier, exponent))
    }
}

/// Events that move the sync status state machine.
public enum SyncStatusEvent: Equatable, Sendable {
    case connectivityChanged(online: Bool, pendingCount: Int)
    case pendingChanged(Int)
    case syncStarted
    case syncSucceeded(at: Date, pendingCount: Int)
    case syncFailed(message: String, at: Date, pendingCount: Int)
    case conflictDetected(rejectedCount: Int, pendingCount: Int)
    case conflictResolved(pendingCount: Int)
}

/// Pure transitions for the sync status state machine.
///
/// Priority while nothing is running: conflict stays until resolved, then
/// offline with queued writes shows as offline-queued, then an unresolved
/// failure shows as error, otherwise idle.
public enum SyncStatusReducer {
    public static func reduce(
        _ status: SyncStatus,
        _ event: SyncStatusEvent,
        backoff: SyncBackoffPolicy = SyncBackoffPolicy()
    ) -> SyncStatus {
        var next = status
        switch event {
        case .connectivityChanged(let online, let pending):
            next.isOnline = online
            next.pendingCount = max(0, pending)
            if next.phase != .syncing {
                next.phase = restingPhase(next)
            }
        case .pendingChanged(let pending):
            next.pendingCount = max(0, pending)
            if next.phase != .syncing {
                next.phase = restingPhase(next)
            }
        case .syncStarted:
            if next.phase != .conflict {
                next.phase = .syncing
            }
        case .syncSucceeded(let at, let pending):
            next.pendingCount = max(0, pending)
            next.lastSyncedAt = at
            next.consecutiveFailures = 0
            next.nextRetryAt = nil
            next.lastError = nil
            next.phase = restingPhase(next, ignoringConflict: false)
        case .syncFailed(let message, let at, let pending):
            next.pendingCount = max(0, pending)
            next.consecutiveFailures += 1
            next.lastError = message
            next.nextRetryAt = at.addingTimeInterval(backoff.delay(afterFailures: next.consecutiveFailures))
            next.phase = next.phase == .conflict ? .conflict : restingPhase(next)
        case .conflictDetected(let rejected, let pending):
            next.pendingCount = max(0, pending)
            next.rejectedCount += max(0, rejected)
            next.phase = .conflict
        case .conflictResolved(let pending):
            next.pendingCount = max(0, pending)
            next.rejectedCount = 0
            if next.phase == .conflict {
                next.phase = .idle
            }
            next.phase = restingPhase(next)
        }
        return next
    }

    /// Phase to show when no sync is in flight.
    static func restingPhase(_ status: SyncStatus, ignoringConflict: Bool = false) -> SyncPhase {
        if status.phase == .conflict && !ignoringConflict { return .conflict }
        if !status.isOnline && status.pendingCount > 0 { return .offlineQueued(status.pendingCount) }
        if status.consecutiveFailures > 0 && status.nextRetryAt != nil { return .error }
        return .idle
    }

    /// Whether a sync may start now. Conflicts must be resolved first, and
    /// automatic attempts respect connectivity and the backoff window.
    public static func canStartSync(_ status: SyncStatus, now: Date, manual: Bool) -> Bool {
        if status.phase == .syncing || status.phase == .conflict { return false }
        if manual { return true }
        if !status.isOnline { return false }
        if status.phase == .error, let retryAt = status.nextRetryAt, now < retryAt { return false }
        return true
    }
}

/// Coordinates the offline queue with the Sanctuary API and keeps a
/// user-facing sync status up to date.
///
/// Writes are queued locally and delivered with their stable idempotency keys,
/// so retries after a failure never apply a write twice. Failures while online
/// schedule exponential backoff; going offline parks queued writes until
/// connectivity returns.
public final class SyncStatusCoordinator {
    public let profileId: Int
    public let backoff: SyncBackoffPolicy
    public private(set) var queue: OfflineSyncQueue
    public private(set) var status: SyncStatus
    private let client: SanctuarySyncClient

    public init(
        profileId: Int,
        client: SanctuarySyncClient,
        queue: OfflineSyncQueue = OfflineSyncQueue(),
        backoff: SyncBackoffPolicy = SyncBackoffPolicy(),
        isOnline: Bool = true,
        lastSyncedAt: Date? = nil
    ) {
        self.profileId = profileId
        self.client = client
        self.queue = queue
        self.backoff = backoff
        var initial = SyncStatus(isOnline: isOnline, pendingCount: queue.count, lastSyncedAt: lastSyncedAt)
        initial.phase = SyncStatusReducer.restingPhase(initial)
        self.status = initial
    }

    private func apply(_ event: SyncStatusEvent) {
        status = SyncStatusReducer.reduce(status, event, backoff: backoff)
    }

    /// Records a local write for later delivery.
    @discardableResult
    public func enqueue(
        _ mutation: PendingMutation,
        baselineCalmMs: Int64? = nil,
        id: String = UUID().uuidString
    ) -> QueuedMutation {
        let entry = queue.enqueue(profileId: profileId, mutation, baselineCalmMs: baselineCalmMs, id: id)
        apply(.pendingChanged(queue.count))
        return entry
    }

    /// Updates connectivity. Coming back online clears the offline-queued phase.
    public func setOnline(_ online: Bool) {
        apply(.connectivityChanged(online: online, pendingCount: queue.count))
    }

    /// Marks that local and server state diverged and needs review.
    public func noteConflict() {
        apply(.conflictDetected(rejectedCount: 0, pendingCount: queue.count))
    }

    /// Clears a conflict after the user or reconciler has settled it.
    public func resolveConflict() {
        apply(.conflictResolved(pendingCount: queue.count))
    }

    /// Seconds until the next automatic retry is allowed, or nil when none is scheduled.
    public func secondsUntilRetry(now: Date) -> TimeInterval? {
        guard status.phase == .error, let retryAt = status.nextRetryAt else { return nil }
        return max(0, retryAt.timeIntervalSince(now))
    }

    /// Flushes queued writes when allowed and refreshes the status.
    ///
    /// A manual sync runs even while offline or inside a backoff window, but
    /// never while a conflict is waiting to be resolved.
    @discardableResult
    public func synchronize(now: Date = Date(), manual: Bool = false) async -> SyncStatus {
        // Without connectivity there is nothing to deliver; keep queued writes parked.
        if !status.isOnline || !SyncStatusReducer.canStartSync(status, now: now, manual: manual) {
            if !status.isOnline && status.phase != .syncing {
                apply(.pendingChanged(queue.count))
            }
            return status
        }
        apply(.syncStarted)
        let report = await queue.flush(using: client)
        let pending = queue.count
        if !report.rejected.isEmpty {
            apply(.conflictDetected(rejectedCount: report.rejected.count, pendingCount: pending))
            if report.stoppedByConnectivity {
                apply(.syncFailed(message: "Connection lost while syncing", at: now, pendingCount: pending))
            }
        } else if report.stoppedByConnectivity {
            apply(.syncFailed(message: "Connection lost while syncing", at: now, pendingCount: pending))
        } else {
            apply(.syncSucceeded(at: now, pendingCount: pending))
        }
        return status
    }

    public func presentation(now: Date = Date()) -> SyncStatusPresentation {
        SyncStatusPresentation.make(for: status, now: now)
    }
}

/// Visual tone for the sync status indicator.
public enum SyncStatusTone: String, Equatable, Sendable {
    case calm
    case active
    case waiting
    case attention
}

/// Cozy, plain-language text for the sync status indicator.
public struct SyncStatusPresentation: Equatable, Sendable {
    public var title: String
    public var detail: String
    public var tone: SyncStatusTone
    public var showsRetry: Bool
    public var accessibilityLabel: String

    public init(title: String, detail: String, tone: SyncStatusTone, showsRetry: Bool, accessibilityLabel: String) {
        self.title = title
        self.detail = detail
        self.tone = tone
        self.showsRetry = showsRetry
        self.accessibilityLabel = accessibilityLabel
    }

    public static func make(for status: SyncStatus, now: Date) -> SyncStatusPresentation {
        let lastSynced = status.lastSyncedAt.map { "Last synced \(relative($0, now: now))" }
            ?? "Not synced yet"
        let title: String
        let detail: String
        let tone: SyncStatusTone
        var retry = false
        switch status.phase {
        case .idle:
            if !status.isOnline {
                title = "Saved on this device"
                detail = "You're offline. \(lastSynced)."
                tone = .waiting
            } else if status.pendingCount > 0 {
                title = waitingTitle(status.pendingCount)
                detail = lastSynced
                tone = .waiting
            } else {
                title = status.lastSyncedAt == nil ? "Saved on this device" : "Up to date"
                detail = lastSynced
                tone = .calm
            }
        case .syncing:
            title = "Settling your pond…"
            detail = status.pendingCount > 0 ? waitingTitle(status.pendingCount) : lastSynced
            tone = .active
        case .offlineQueued(let count):
            title = waitingTitle(count)
            detail = "You're offline. Your changes are safe here. \(lastSynced)."
            tone = .waiting
        case .conflict:
            let n = status.rejectedCount
            title = "Your pond needs a gentle look"
            detail = n > 0
                ? "\(n) \(n == 1 ? "change" : "changes") couldn't be saved to the sanctuary."
                : "Some changes differ from the sanctuary."
            tone = .attention
            retry = false
        case .error:
            title = "Sync will try again soon"
            if let retryAt = status.nextRetryAt {
                let seconds = Int(max(0, retryAt.timeIntervalSince(now)).rounded(.up))
                detail = seconds > 0 ? "Next try in \(seconds)s. \(lastSynced)." : "Ready to try again. \(lastSynced)."
            } else {
                detail = lastSynced
            }
            tone = .attention
            retry = true
        }
        return SyncStatusPresentation(
            title: title,
            detail: detail,
            tone: tone,
            showsRetry: retry,
            accessibilityLabel: "Sync status: \(title). \(detail)"
        )
    }

    static func waitingTitle(_ count: Int) -> String {
        count == 1 ? "1 change waiting to sync" : "\(count) changes waiting to sync"
    }

    static func relative(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 {
            let m = Int(seconds / 60)
            return m == 1 ? "1 minute ago" : "\(m) minutes ago"
        }
        if seconds < 86_400 {
            let h = Int(seconds / 3600)
            return h == 1 ? "1 hour ago" : "\(h) hours ago"
        }
        let d = Int(seconds / 86_400)
        return d == 1 ? "yesterday" : "\(d) days ago"
    }
}
