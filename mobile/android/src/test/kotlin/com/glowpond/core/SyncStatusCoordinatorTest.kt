package com.glowpond.core

import com.glowpond.ui.SyncStatusPresentation
import com.glowpond.ui.SyncStatusTone
import com.glowpond.ui.SyncStatusViewModel
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class SyncStatusCoordinatorTest {
    private val t0 = 1_800_000_000_000L

    private fun calm(ms: Long = 60_000L) = PendingMutation.RecordCalm(RecordCalmRequest(sessionDay = "2026-12-26", calmMsDelta = ms))

    private fun coordinator(fake: FakeSanctuary, online: Boolean = true) = SyncStatusCoordinator(
        profileId = 1,
        client = SanctuarySyncClient(transport = fake.transport()),
        isOnline = online,
    )

    @Test
    fun backoffDoublesAndCaps() {
        val policy = SyncBackoffPolicy(baseDelayMs = 2_000, multiplier = 2.0, maxDelayMs = 120_000)
        assertEquals(0L, policy.delayMs(0))
        assertEquals(2_000L, policy.delayMs(1))
        assertEquals(4_000L, policy.delayMs(2))
        assertEquals(8_000L, policy.delayMs(3))
        assertEquals(120_000L, policy.delayMs(7))
        assertEquals(120_000L, policy.delayMs(500))
    }

    @Test
    fun offlineWithQueuedWritesShowsOfflineQueued() {
        var status = SyncStatusReducer.reduce(SyncStatus(), SyncStatusEvent.PendingChanged(2))
        assertEquals(SyncPhase.Idle, status.phase)
        status = SyncStatusReducer.reduce(status, SyncStatusEvent.ConnectivityChanged(false, 2))
        assertEquals(SyncPhase.OfflineQueued(2), status.phase)
        status = SyncStatusReducer.reduce(status, SyncStatusEvent.PendingChanged(3))
        assertEquals(SyncPhase.OfflineQueued(3), status.phase)
        status = SyncStatusReducer.reduce(status, SyncStatusEvent.ConnectivityChanged(true, 3))
        assertEquals(SyncPhase.Idle, status.phase)
    }

    @Test
    fun offlineWithoutQueuedWritesStaysIdle() {
        val status = SyncStatusReducer.reduce(SyncStatus(), SyncStatusEvent.ConnectivityChanged(false, 0))
        assertEquals(SyncPhase.Idle, status.phase)
        assertFalse(status.isOnline)
    }

    @Test
    fun conflictTakesPriorityUntilResolved() {
        var status = SyncStatusReducer.reduce(SyncStatus(), SyncStatusEvent.ConflictDetected(1, 0))
        assertEquals(SyncPhase.Conflict, status.phase)
        status = SyncStatusReducer.reduce(status, SyncStatusEvent.ConnectivityChanged(false, 2))
        assertEquals(SyncPhase.Conflict, status.phase)
        assertFalse(SyncStatusReducer.canStartSync(status, t0, manual = true))
        status = SyncStatusReducer.reduce(status, SyncStatusEvent.ConflictResolved(2))
        assertEquals(SyncPhase.OfflineQueued(2), status.phase)
        assertEquals(0, status.rejectedCount)
    }

    @Test
    fun failureSchedulesBackoffAndSuccessClearsIt() {
        var status = SyncStatusReducer.reduce(SyncStatus(), SyncStatusEvent.SyncStarted)
        assertEquals(SyncPhase.Syncing, status.phase)
        status = SyncStatusReducer.reduce(status, SyncStatusEvent.SyncFailed("lost", t0, 1))
        assertEquals(SyncPhase.Error, status.phase)
        assertEquals(t0 + 2_000, status.nextRetryAtMs)
        assertFalse(SyncStatusReducer.canStartSync(status, t0 + 1_000, manual = false))
        assertTrue(SyncStatusReducer.canStartSync(status, t0 + 1_000, manual = true))
        assertTrue(SyncStatusReducer.canStartSync(status, t0 + 2_000, manual = false))

        status = SyncStatusReducer.reduce(status, SyncStatusEvent.SyncFailed("lost", t0, 1))
        assertEquals(2, status.consecutiveFailures)
        assertEquals(t0 + 4_000, status.nextRetryAtMs)

        status = SyncStatusReducer.reduce(status, SyncStatusEvent.SyncSucceeded(t0 + 5_000, 0))
        assertEquals(SyncPhase.Idle, status.phase)
        assertEquals(0, status.consecutiveFailures)
        assertNull(status.nextRetryAtMs)
        assertNull(status.lastError)
        assertEquals(t0 + 5_000, status.lastSyncedAtMs)
    }

    @Test
    fun successfulSyncDeliversQueueAndRecordsLastSynced() {
        val fake = FakeSanctuary()
        val c = coordinator(fake)
        val entry = c.enqueue(calm(), baselineCalmMs = 0, id = "calm-1")
        assertEquals("calm-1", entry.effectiveIdempotencyKey)
        assertEquals(1, c.status.pendingCount)

        val status = c.synchronize(t0)
        assertEquals(SyncPhase.Idle, status.phase)
        assertEquals(0, status.pendingCount)
        assertEquals(t0, status.lastSyncedAtMs)
        assertTrue(c.queue.isEmpty)
        assertEquals(60_000L, fake.calmByDay["2026-12-26"])
        assertEquals("Up to date", SyncStatusPresentation.make(c.status, t0).title)
    }

    @Test
    fun offlineSyncParksWritesWithoutContactingServer() {
        val fake = FakeSanctuary()
        val c = coordinator(fake)
        c.enqueue(calm(), id = "a")
        c.enqueue(calm(), id = "b")
        c.setOnline(false)
        assertEquals(SyncPhase.OfflineQueued(2), c.status.phase)

        var status = c.synchronize(t0, manual = true)
        assertEquals(SyncPhase.OfflineQueued(2), status.phase)
        assertEquals(0, fake.sessionPosts)
        assertNull(status.lastSyncedAtMs)

        c.setOnline(true)
        assertEquals(SyncPhase.Idle, c.status.phase)
        status = c.synchronize(t0)
        assertEquals(SyncPhase.Idle, status.phase)
        assertEquals(0, status.pendingCount)
        assertEquals(2, fake.sessionPosts)
    }

    @Test
    fun failureBacksOffAndManualRetryDelivers() {
        val fake = FakeSanctuary()
        fake.offline = true
        val c = coordinator(fake)
        c.enqueue(calm(), baselineCalmMs = 0, id = "retry-key")

        var status = c.synchronize(t0)
        assertEquals(SyncPhase.Error, status.phase)
        assertEquals(1, status.pendingCount)
        assertEquals(t0 + 2_000, status.nextRetryAtMs)
        assertEquals(2_000L, c.millisUntilRetry(t0))

        val postsBefore = fake.sessionPosts
        status = c.synchronize(t0 + 1_000)
        assertEquals(SyncPhase.Error, status.phase)
        assertEquals(postsBefore, fake.sessionPosts)

        status = c.synchronize(t0 + 2_000)
        assertEquals(2, status.consecutiveFailures)
        assertEquals(t0 + 6_000, status.nextRetryAtMs)

        fake.offline = false
        status = c.synchronize(t0 + 3_000, manual = true)
        assertEquals(SyncPhase.Idle, status.phase)
        assertEquals(t0 + 3_000, status.lastSyncedAtMs)
        assertEquals(60_000L, fake.calmByDay["2026-12-26"])
        assertNull(c.millisUntilRetry(t0))
    }

    @Test
    fun rejectedWriteBecomesConflictAndBlocksSync() {
        val fake = FakeSanctuary()
        fake.rejectReflections = true
        val c = coordinator(fake)
        c.enqueue(PendingMutation.AddReflection(AddReflectionRequest("2026-12-26", noteText = "")), id = "bad")

        var status = c.synchronize(t0)
        assertEquals(SyncPhase.Conflict, status.phase)
        assertEquals(1, status.rejectedCount)
        assertNull(status.lastSyncedAtMs)
        assertEquals(SyncStatusTone.ATTENTION, SyncStatusPresentation.make(c.status, t0).tone)

        c.enqueue(calm(), id = "later")
        status = c.synchronize(t0 + 60_000, manual = true)
        assertEquals(SyncPhase.Conflict, status.phase)
        assertEquals(1, c.queue.count)

        c.resolveConflict()
        assertEquals(SyncPhase.Idle, c.status.phase)
        status = c.synchronize(t0 + 61_000)
        assertEquals(SyncPhase.Idle, status.phase)
        assertEquals(0, status.pendingCount)
    }

    @Test
    fun goingOfflineDuringErrorShowsQueuedWrites() {
        val fake = FakeSanctuary()
        fake.offline = true
        val c = coordinator(fake)
        c.enqueue(calm(), id = "x")
        c.synchronize(t0)
        assertEquals(SyncPhase.Error, c.status.phase)
        c.setOnline(false)
        assertEquals(SyncPhase.OfflineQueued(1), c.status.phase)
        c.setOnline(true)
        assertEquals(SyncPhase.Error, c.status.phase)
    }

    @Test
    fun presentationCopyIsGentleAndDescriptive() {
        val synced = SyncStatus(phase = SyncPhase.Idle, lastSyncedAtMs = t0)
        assertEquals("Last synced just now", SyncStatusPresentation.make(synced, t0 + 30_000).detail)
        assertEquals("Last synced 1 minute ago", SyncStatusPresentation.make(synced, t0 + 60_000).detail)
        assertEquals("Last synced 10 minutes ago", SyncStatusPresentation.make(synced, t0 + 600_000).detail)
        assertEquals("Last synced 2 hours ago", SyncStatusPresentation.make(synced, t0 + 7_200_000).detail)
        assertEquals("Last synced yesterday", SyncStatusPresentation.make(synced, t0 + 90_000_000).detail)

        val fresh = SyncStatusPresentation.make(SyncStatus(), t0)
        assertEquals("Saved on this device", fresh.title)
        assertEquals("Not synced yet", fresh.detail)

        assertEquals("1 change waiting to sync", SyncStatusPresentation.make(SyncStatus(SyncPhase.OfflineQueued(1), isOnline = false, pendingCount = 1), t0).title)
        val many = SyncStatusPresentation.make(SyncStatus(SyncPhase.OfflineQueued(3), isOnline = false, pendingCount = 3), t0)
        assertEquals("3 changes waiting to sync", many.title)
        assertEquals(SyncStatusTone.WAITING, many.tone)

        val error = SyncStatusPresentation.make(
            SyncStatus(SyncPhase.Error, pendingCount = 1, lastSyncedAtMs = t0, consecutiveFailures = 1, nextRetryAtMs = t0 + 8_000),
            t0 + 3_000,
        )
        assertTrue(error.showsRetry)
        assertTrue(error.detail.startsWith("Next try in 5s."), error.detail)
        assertTrue(error.contentDescription.startsWith("Sync status: Sync will try again soon."))

        val conflict = SyncStatusPresentation.make(SyncStatus(SyncPhase.Conflict, rejectedCount = 2), t0)
        assertEquals("2 changes couldn't be saved to the sanctuary.", conflict.detail)
        assertFalse(conflict.showsRetry)

        assertEquals(SyncStatusTone.ACTIVE, SyncStatusPresentation.make(SyncStatus(SyncPhase.Syncing), t0).tone)
    }

    @Test
    fun viewModelTracksCoordinatorAndRetriesManually() {
        val fake = FakeSanctuary()
        val c = coordinator(fake)
        val vm = SyncStatusViewModel(c)
        assertEquals("Saved on this device", vm.presentation.title)

        c.enqueue(calm(), id = "vm-1")
        vm.setOnline(false, t0)
        assertEquals("1 change waiting to sync", vm.presentation.title)

        vm.setOnline(true, t0)
        fake.offline = true
        c.synchronize(t0)
        vm.refresh(t0)
        assertEquals("Sync will try again soon", vm.presentation.title)
        assertTrue(vm.presentation.showsRetry)

        fake.offline = false
        val after = vm.retryNow(t0 + 500)
        assertEquals("Up to date", after.title)
        assertEquals(60_000L, fake.calmByDay["2026-12-26"])
    }
}
