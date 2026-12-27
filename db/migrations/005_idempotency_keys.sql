-- GlowPond migration 005: idempotency keys for safe retries of sanctuary writes
--
-- Mobile companions replay queued offline writes after connectivity returns. A
-- retry can arrive after the first attempt already committed but its response
-- was lost, which would otherwise double-count additive calm time or insert a
-- duplicate reflection. Each keyed write reserves its Idempotency-Key here,
-- then stores the response so an identical retry replays it instead of
-- applying the write again.
PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS idempotency_keys (
    idempotency_key TEXT PRIMARY KEY
        CHECK (length(idempotency_key) BETWEEN 1 AND 255),
    request_fingerprint TEXT NOT NULL
        CHECK (length(request_fingerprint) = 64),
    reservation_id TEXT NOT NULL,
    state TEXT NOT NULL DEFAULT 'in_progress'
        CHECK (state IN ('in_progress', 'completed')),
    response_status INTEGER
        CHECK (response_status IS NULL OR response_status BETWEEN 100 AND 599),
    response_body TEXT,
    response_headers TEXT NOT NULL DEFAULT '{}',
    created_at TEXT NOT NULL,
    reserved_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_idempotency_keys_expires_at
    ON idempotency_keys (expires_at);
