-- GlowPond migration 002: reflection journal and cross-device sync checkpoints
PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS reflection_notes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    profile_id INTEGER NOT NULL,
    session_day TEXT NOT NULL,
    mood_tag TEXT NOT NULL DEFAULT 'calm'
        CHECK (mood_tag IN ('calm', 'grounded', 'rested', 'grateful', 'tender', 'quiet')),
    note_text TEXT NOT NULL
        CHECK (length(trim(note_text)) > 0 AND length(note_text) <= 280),
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    FOREIGN KEY (profile_id) REFERENCES sanctuary_profiles(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS sync_checkpoints (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    profile_id INTEGER NOT NULL,
    device_id TEXT NOT NULL
        CHECK (length(trim(device_id)) > 0 AND length(device_id) <= 80),
    platform TEXT NOT NULL
        CHECK (platform IN ('web', 'ios', 'macos', 'android')),
    client_revision INTEGER NOT NULL DEFAULT 0
        CHECK (client_revision >= 0),
    state_hash TEXT NOT NULL
        CHECK (length(state_hash) = 64),
    last_synced_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    UNIQUE (profile_id, device_id),
    FOREIGN KEY (profile_id) REFERENCES sanctuary_profiles(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_reflection_notes_profile_day
    ON reflection_notes (profile_id, session_day DESC, id DESC);

CREATE INDEX IF NOT EXISTS idx_sync_checkpoints_profile_platform
    ON sync_checkpoints (profile_id, platform);

CREATE VIEW IF NOT EXISTS v_weekly_sanctuary_summary AS
SELECT
    p.id AS profile_id,
    p.display_name,
    p.days_visited,
    COUNT(DISTINCT s.id) AS total_sessions,
    COALESCE(SUM(CASE WHEN s.completed = 1 THEN 1 ELSE 0 END), 0) AS completed_sessions,
    COALESCE(CAST(SUM(s.calm_ms) / 60000 AS INTEGER), 0) AS total_calm_minutes,
    ROUND(
        COALESCE(
            AVG(MIN(1.0, CAST(s.calm_ms AS REAL) / (s.target_minutes * 60000.0))),
            0.0
        ),
        4
    ) AS avg_progress_ratio,
    (
        SELECT COUNT(*)
        FROM reflection_notes r
        WHERE r.profile_id = p.id
    ) AS reflection_count,
    MAX(s.session_day) AS latest_session_day
FROM sanctuary_profiles p
LEFT JOIN lotus_sessions s ON s.profile_id = p.id
GROUP BY p.id, p.display_name, p.days_visited;
