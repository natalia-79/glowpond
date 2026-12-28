import XCTest
@testable import GlowPondCore

final class SyncStatusCoordinatorTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func calm(_ ms: Int64 = 60_000) -> PendingMutation {
        .recordCalm(RecordCalmRequest(sessionDay: "2026-12-26", calmMsDelta: ms))
    }

    private func coordinator(_ fake: FakeSanctuary, queue: OfflineSyncQueue = OfflineSyncQueue(), online: Bool = true) -> SyncStatusCoordinator {
        SyncStatusCoordinator(
            profileId: 1,
            client: SanctuarySyncClient(transport: fake.transport()),
            queue: queue,
            isOnline: online
        )
    }

    // MARK: Backoff

    func testBackoffDoublesAndCaps() {
        let policy = SyncBackoffPolicy(baseDelay: 2, multiplier: 2, maxDelay: 120)
        XCTAssertEqual(policy.delay(afterFailures: 0), 0)
        XCTAssertEqual(policy.delay(afterFailures: 1), 2)
        XCTAssertEqual(policy.delay(afterFailures: 2), 4)
        XCTAssertEqual(policy.delay(afterFailures: 3), 8)
        XCTAssertEqual(policy.delay(afterFailures: 7), 120)
        XCTAssertEqual(policy.delay(afterFailures: 500), 120)
    }

    // MARK: Reducer

    func testOfflineWithQueuedWritesShowsOfflineQueued() {
        var status = SyncStatus()
        status = SyncStatusReducer.reduce(status, .pendingChanged(2))
        XCTAssertEqual(status.phase, .idle)
        status = SyncStatusReducer.reduce(status, .connectivityChanged(online: false, pendingCount: 2))
        XCTAssertEqual(status.phase, .offlineQueued(2))
        status = SyncStatusReducer.reduce(status, .pendingChanged(3))
        XCTAssertEqual(status.phase, .offlineQueued(3))
        status = SyncStatusReducer.reduce(status, .connectivityChanged(online: true, pendingCount: 3))
        XCTAssertEqual(status.phase, .idle)
    }

    func testOfflineWithoutQueuedWritesStaysIdle() {
        let status = SyncStatusReducer.reduce(SyncStatus(), .connectivityChanged(online: false, pendingCount: 0))
        XCTAssertEqual(status.phase, .idle)
        XCTAssertFalse(status.isOnline)
    }

    func testConflictTakesPriorityUntilResolved() {
        var status = SyncStatusReducer.reduce(SyncStatus(), .conflictDetected(rejectedCount: 1, pendingCount: 0))
        XCTAssertEqual(status.phase, .conflict)
        status = SyncStatusReducer.reduce(status, .connectivityChanged(online: false, pendingCount: 2))
        XCTAssertEqual(status.phase, .conflict)
        XCTAssertFalse(SyncStatusReducer.canStartSync(status, now: t0, manual: true))
        status = SyncStatusReducer.reduce(status, .conflictResolved(pendingCount: 2))
        XCTAssertEqual(status.phase, .offlineQueued(2))
        XCTAssertEqual(status.rejectedCount, 0)
    }

    func testFailureSchedulesBackoffAndSuccessClearsIt() {
        var status = SyncStatusReducer.reduce(SyncStatus(), .syncStarted)
        XCTAssertEqual(status.phase, .syncing)
        status = SyncStatusReducer.reduce(status, .syncFailed(message: "lost", at: t0, pendingCount: 1))
        XCTAssertEqual(status.phase, .error)
        XCTAssertEqual(status.nextRetryAt, t0.addingTimeInterval(2))
        XCTAssertFalse(SyncStatusReducer.canStartSync(status, now: t0.addingTimeInterval(1), manual: false))
        XCTAssertTrue(SyncStatusReducer.canStartSync(status, now: t0.addingTimeInterval(1), manual: true))
        XCTAssertTrue(SyncStatusReducer.canStartSync(status, now: t0.addingTimeInterval(2), manual: false))

        status = SyncStatusReducer.reduce(status, .syncFailed(message: "lost", at: t0, pendingCount: 1))
        XCTAssertEqual(status.consecutiveFailures, 2)
        XCTAssertEqual(status.nextRetryAt, t0.addingTimeInterval(4))

        status = SyncStatusReducer.reduce(status, .syncSucceeded(at: t0.addingTimeInterval(5), pendingCount: 0))
        XCTAssertEqual(status.phase, .idle)
        XCTAssertEqual(status.consecutiveFailures, 0)
        XCTAssertNil(status.nextRetryAt)
        XCTAssertNil(status.lastError)
        XCTAssertEqual(status.lastSyncedAt, t0.addingTimeInterval(5))
    }

    // MARK: Coordinator

    func testSuccessfulSyncDeliversQueueAndRecordsLastSynced() async {
        let fake = FakeSanctuary()
        let c = coordinator(fake)
        let entry = c.enqueue(calm(), baselineCalmMs: 0, id: "calm-1")
        XCTAssertEqual(entry.effectiveIdempotencyKey, "calm-1")
        XCTAssertEqual(c.status.pendingCount, 1)

        let status = await c.synchronize(now: t0)
        XCTAssertEqual(status.phase, .idle)
        XCTAssertEqual(status.pendingCount, 0)
        XCTAssertEqual(status.lastSyncedAt, t0)
        XCTAssertTrue(c.queue.isEmpty)
        XCTAssertEqual(fake.calmByDay["2026-12-26"], 60_000)
        XCTAssertEqual(c.presentation(now: t0).title, "Up to date")
    }

    func testOfflineSyncParksWritesWithoutContactingServer() async {
        let fake = FakeSanctuary()
        let c = coordinator(fake)
        c.enqueue(calm(), id: "a")
        c.enqueue(calm(), id: "b")
        c.setOnline(false)
        XCTAssertEqual(c.status.phase, .offlineQueued(2))

        let status = await c.synchronize(now: t0, manual: true)
        XCTAssertEqual(status.phase, .offlineQueued(2))
        XCTAssertEqual(fake.sessionPosts, 0)
        XCTAssertNil(status.lastSyncedAt)

        c.setOnline(true)
        XCTAssertEqual(c.status.phase, .idle)
        let after = await c.synchronize(now: t0)
        XCTAssertEqual(after.phase, .idle)
        XCTAssertEqual(after.pendingCount, 0)
        XCTAssertEqual(fake.sessionPosts, 2)
    }

    func testFailureBacksOffAndRetryReusesIdempotencyKey() async {
        let fake = FakeSanctuary()
        fake.offline = true
        let c = coordinator(fake)
        c.enqueue(calm(), baselineCalmMs: 0, id: "retry-key")

        var status = await c.synchronize(now: t0)
        XCTAssertEqual(status.phase, .error)
        XCTAssertEqual(status.pendingCount, 1)
        XCTAssertEqual(status.nextRetryAt, t0.addingTimeInterval(2))
        XCTAssertEqual(c.secondsUntilRetry(now: t0), 2)

        // Automatic retry inside the backoff window does nothing.
        let postsBefore = fake.sessionPosts
        status = await c.synchronize(now: t0.addingTimeInterval(1))
        XCTAssertEqual(status.phase, .error)
        XCTAssertEqual(fake.sessionPosts, postsBefore)

        status = await c.synchronize(now: t0.addingTimeInterval(2))
        XCTAssertEqual(status.consecutiveFailures, 2)
        XCTAssertEqual(status.nextRetryAt, t0.addingTimeInterval(6))

        fake.offline = false
        status = await c.synchronize(now: t0.addingTimeInterval(3), manual: true)
        XCTAssertEqual(status.phase, .idle)
        XCTAssertEqual(status.lastSyncedAt, t0.addingTimeInterval(3))
        XCTAssertEqual(fake.calmByDay["2026-12-26"], 60_000)
        XCTAssertNil(c.secondsUntilRetry(now: t0))
    }

    func testRejectedWriteBecomesConflictAndBlocksSync() async {
        let fake = FakeSanctuary()
        fake.rejectReflections = true
        let c = coordinator(fake)
        c.enqueue(.addReflection(AddReflectionRequest(sessionDay: "2026-12-26", moodTag: .calm, noteText: "")), id: "bad")

        var status = await c.synchronize(now: t0)
        XCTAssertEqual(status.phase, .conflict)
        XCTAssertEqual(status.rejectedCount, 1)
        XCTAssertNil(status.lastSyncedAt)
        XCTAssertEqual(c.presentation(now: t0).tone, .attention)

        c.enqueue(calm(), id: "later")
        status = await c.synchronize(now: t0.addingTimeInterval(60), manual: true)
        XCTAssertEqual(status.phase, .conflict)
        XCTAssertEqual(c.queue.count, 1)

        c.resolveConflict()
        XCTAssertEqual(c.status.phase, .idle)
        status = await c.synchronize(now: t0.addingTimeInterval(61))
        XCTAssertEqual(status.phase, .idle)
        XCTAssertEqual(status.pendingCount, 0)
    }

    func testGoingOfflineDuringErrorShowsQueuedWrites() async {
        let fake = FakeSanctuary()
        fake.offline = true
        let c = coordinator(fake)
        c.enqueue(calm(), id: "x")
        _ = await c.synchronize(now: t0)
        XCTAssertEqual(c.status.phase, .error)
        c.setOnline(false)
        XCTAssertEqual(c.status.phase, .offlineQueued(1))
        c.setOnline(true)
        XCTAssertEqual(c.status.phase, .error)
    }

    // MARK: Presentation

    func testPresentationCopyIsGentleAndDescriptive() {
        let synced = SyncStatus(phase: .idle, lastSyncedAt: t0)
        XCTAssertEqual(SyncStatusPresentation.make(for: synced, now: t0.addingTimeInterval(30)).detail, "Last synced just now")
        XCTAssertEqual(SyncStatusPresentation.make(for: synced, now: t0.addingTimeInterval(60)).detail, "Last synced 1 minute ago")
        XCTAssertEqual(SyncStatusPresentation.make(for: synced, now: t0.addingTimeInterval(600)).detail, "Last synced 10 minutes ago")
        XCTAssertEqual(SyncStatusPresentation.make(for: synced, now: t0.addingTimeInterval(7200)).detail, "Last synced 2 hours ago")
        XCTAssertEqual(SyncStatusPresentation.make(for: synced, now: t0.addingTimeInterval(90_000)).detail, "Last synced yesterday")

        let fresh = SyncStatusPresentation.make(for: SyncStatus(), now: t0)
        XCTAssertEqual(fresh.title, "Saved on this device")
        XCTAssertEqual(fresh.detail, "Not synced yet")

        let queued = SyncStatusPresentation.make(for: SyncStatus(phase: .offlineQueued(1), isOnline: false, pendingCount: 1), now: t0)
        XCTAssertEqual(queued.title, "1 change waiting to sync")
        XCTAssertEqual(queued.tone, .waiting)

        let many = SyncStatusPresentation.make(for: SyncStatus(phase: .offlineQueued(3), isOnline: false, pendingCount: 3), now: t0)
        XCTAssertEqual(many.title, "3 changes waiting to sync")

        let error = SyncStatusPresentation.make(
            for: SyncStatus(phase: .error, pendingCount: 1, lastSyncedAt: t0, consecutiveFailures: 1, nextRetryAt: t0.addingTimeInterval(8)),
            now: t0.addingTimeInterval(3)
        )
        XCTAssertTrue(error.showsRetry)
        XCTAssertTrue(error.detail.hasPrefix("Next try in 5s."), error.detail)
        XCTAssertTrue(error.accessibilityLabel.hasPrefix("Sync status: Sync will try again soon."))

        let conflict = SyncStatusPresentation.make(for: SyncStatus(phase: .conflict, rejectedCount: 2), now: t0)
        XCTAssertEqual(conflict.detail, "2 changes couldn't be saved to the sanctuary.")
        XCTAssertFalse(conflict.showsRetry)

        let syncing = SyncStatusPresentation.make(for: SyncStatus(phase: .syncing), now: t0)
        XCTAssertEqual(syncing.tone, .active)
    }
}
