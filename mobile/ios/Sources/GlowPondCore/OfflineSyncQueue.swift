import Foundation

/// A sanctuary write captured while offline.
public enum PendingMutation: Codable, Equatable, Sendable {
    case recordCalm(RecordCalmRequest)
    case addReflection(AddReflectionRequest)
    case updateComfort(UpdateComfortRequest)
}

/// Queue entry with the server baseline observed when the write was captured.
public struct QueuedMutation: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var profileId: Int
    public var sequence: Int
    public var attempts: Int
    public var mutation: PendingMutation
    /// Calm milliseconds already stored server-side for the session day when enqueued.
    public var baselineCalmMs: Int64?
    /// Whether a previous delivery attempt failed after the request may have reached the server.
    public var deliveryUncertain: Bool
    /// Stable key sent as `Idempotency-Key` on every delivery attempt of this entry.
    public var idempotencyKey: String?

    public init(
        id: String = UUID().uuidString,
        profileId: Int,
        sequence: Int,
        attempts: Int = 0,
        mutation: PendingMutation,
        baselineCalmMs: Int64? = nil,
        deliveryUncertain: Bool = false,
        idempotencyKey: String? = nil
    ) {
        self.id = id
        self.profileId = profileId
        self.sequence = sequence
        self.attempts = attempts
        self.mutation = mutation
        self.baselineCalmMs = baselineCalmMs
        self.deliveryUncertain = deliveryUncertain
        self.idempotencyKey = idempotencyKey
    }

    /// The idempotency key for this entry. Entries restored from storage written
    /// before keys were recorded fall back to their stable entry id.
    public var effectiveIdempotencyKey: String {
        if let key = idempotencyKey, !key.isEmpty { return key }
        return id
    }
}

/// Outcome of flushing the offline queue.
public struct FlushReport: Equatable, Sendable {
    public var delivered: Int = 0
    public var skippedAsAlreadyApplied: Int = 0
    public var rejected: [QueuedMutation] = []
    public var remaining: Int = 0
    public var stoppedByConnectivity: Bool = false
}

/// Durable, ordered queue of sanctuary writes made while offline.
///
/// Entries are replayed in capture order. Calm-time writes are additive on the
/// server, so a retry after an uncertain delivery first checks whether the
/// server already holds the delta relative to the baseline captured at enqueue.
/// Each entry also carries a stable idempotency key that is sent with every
/// attempt, letting the server replay the original response instead of
/// applying a retried write twice.
public struct OfflineSyncQueue: Codable, Equatable, Sendable {
    public private(set) var entries: [QueuedMutation]
    public private(set) var nextSequence: Int
    public var maxAttempts: Int

    public init(entries: [QueuedMutation] = [], nextSequence: Int = 1, maxAttempts: Int = 5) {
        self.entries = entries.sorted { $0.sequence < $1.sequence }
        self.nextSequence = max(nextSequence, (entries.map(\.sequence).max() ?? 0) + 1)
        self.maxAttempts = maxAttempts
    }

    public var isEmpty: Bool { entries.isEmpty }
    public var count: Int { entries.count }

    @discardableResult
    public mutating func enqueue(
        profileId: Int,
        _ mutation: PendingMutation,
        baselineCalmMs: Int64? = nil,
        id: String = UUID().uuidString,
        idempotencyKey: String? = nil
    ) -> QueuedMutation {
        // Comfort updates are idempotent: keep only the latest pending update per profile.
        if case .updateComfort = mutation {
            entries.removeAll {
                guard $0.profileId == profileId else { return false }
                if case .updateComfort = $0.mutation { return true }
                return false
            }
        }
        let entry = QueuedMutation(
            id: id,
            profileId: profileId,
            sequence: nextSequence,
            mutation: mutation,
            baselineCalmMs: baselineCalmMs,
            idempotencyKey: idempotencyKey ?? id
        )
        nextSequence += 1
        entries.append(entry)
        return entry
    }

    public func pendingCalmMs(profileId: Int, day: String) -> Int64 {
        entries.reduce(0) { total, entry in
            guard entry.profileId == profileId, case .recordCalm(let req) = entry.mutation, req.sessionDay == day else {
                return total
            }
            return total + req.calmMsDelta
        }
    }

    public func encoded() throws -> Data {
        try ServiceCoding.encode(self)
    }

    public static func decode(_ data: Data) throws -> OfflineSyncQueue {
        try ServiceCoding.decode(OfflineSyncQueue.self, from: data)
    }

    static func isRetryable(_ error: Error) -> Bool {
        if case ServiceClientError.httpStatus(let code, _) = error {
            // 409 means an earlier attempt with the same idempotency key is still
            // being processed; retrying later replays its stored response.
            return code == 408 || code == 409 || code == 429 || code >= 500
        }
        if case ServiceClientError.decoding = error {
            return false
        }
        if case ServiceClientError.invalidRequest = error {
            return false
        }
        return true
    }

    static func isUncertain(_ error: Error) -> Bool {
        if case ServiceClientError.transport = error { return true }
        if case ServiceClientError.httpStatus(let code, _) = error { return code >= 500 }
        return false
    }

    /// Replays queued writes in order. Stops at the first connectivity failure.
    public mutating func flush(using client: SanctuarySyncClient) async -> FlushReport {
        var report = FlushReport()
        while let entry = entries.first {
            do {
                if try await alreadyApplied(entry, client: client) {
                    entries.removeFirst()
                    report.skippedAsAlreadyApplied += 1
                    continue
                }
                try await deliver(entry, client: client)
                entries.removeFirst()
                report.delivered += 1
            } catch {
                if Self.isRetryable(error) {
                    entries[0].attempts += 1
                    if Self.isUncertain(error) {
                        entries[0].deliveryUncertain = true
                    }
                    if entries[0].attempts >= maxAttempts {
                        report.rejected.append(entries.removeFirst())
                        continue
                    }
                    report.stoppedByConnectivity = true
                    break
                }
                report.rejected.append(entries.removeFirst())
            }
        }
        report.remaining = entries.count
        return report
    }

    private func deliver(_ entry: QueuedMutation, client: SanctuarySyncClient) async throws {
        let key = entry.effectiveIdempotencyKey
        switch entry.mutation {
        case .recordCalm(let req):
            try await client.recordCalm(profileId: entry.profileId, req, idempotencyKey: key)
        case .addReflection(let req):
            try await client.addReflection(profileId: entry.profileId, req, idempotencyKey: key)
        case .updateComfort(let req):
            try await client.updateComfort(profileId: entry.profileId, req, idempotencyKey: key)
        }
    }

    private func alreadyApplied(_ entry: QueuedMutation, client: SanctuarySyncClient) async throws -> Bool {
        guard entry.deliveryUncertain else { return false }
        switch entry.mutation {
        case .recordCalm(let req):
            guard let baseline = entry.baselineCalmMs, req.calmMsDelta > 0 else { return false }
            let sessions = try await client.sessions(profileId: entry.profileId, limit: 90)
            guard let day = sessions.first(where: { $0.sessionDay == req.sessionDay }) else { return false }
            return day.calmMs >= min(LotusGoal.maxDailyMilliseconds, baseline + req.calmMsDelta)
        case .addReflection(let req):
            let notes = try await client.reflections(profileId: entry.profileId, limit: 100)
            return notes.contains {
                $0.sessionDay == req.sessionDay
                    && $0.noteText == req.noteText.trimmingCharacters(in: .whitespacesAndNewlines)
                    && $0.moodTag == req.moodTag.rawValue
            }
        case .updateComfort:
            return false
        }
    }
}
