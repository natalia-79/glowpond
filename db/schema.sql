-- GlowPond local sanctuary storage schema (SQLite 3 compatible)
PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS sanctuary_profiles (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    display_name TEXT NOT NULL DEFAULT 'Guest',
    preferred_scene TEXT NOT NULL DEFAULT 'mist'
        CHECK (preferred_scene IN ('mist', 'dawn', 'dusk', 'moonlit')),
    daily_target_minutes INTEGER NOT NULL DEFAULT 5
        CHECK (daily_target_minutes IN (2, 5, 10, 15, 20)),
    days_visited INTEGER NOT NULL DEFAULT 0
        CHECK (days_visited >= 0),
    last_visit_day TEXT,
    welcomed INTEGER NOT NULL DEFAULT 0
        CHECK (welcomed IN (0, 1)),
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

CREATE TABLE IF NOT EXISTS comfort_preferences (
    profile_id INTEGER PRIMARY KEY,
    motion TEXT NOT NULL DEFAULT 'gentle'
        CHECK (motion IN ('still', 'gentle', 'flowing')),
    theme TEXT NOT NULL DEFAULT 'mist'
        CHECK (theme IN ('mist', 'paper', 'contrast')),
    text_density TEXT NOT NULL DEFAULT 'standard'
        CHECK (text_density IN ('standard', 'spacious')),
    reduce_motion_override INTEGER NOT NULL DEFAULT 0
        CHECK (reduce_motion_override IN (0, 1)),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    FOREIGN KEY (profile_id) REFERENCES sanctuary_profiles(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS daily_intentions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    profile_id INTEGER NOT NULL,
    title TEXT NOT NULL
        CHECK (length(trim(title)) > 0 AND length(title) <= 40),
    is_preset INTEGER NOT NULL DEFAULT 0
        CHECK (is_preset IN (0, 1)),
    active INTEGER NOT NULL DEFAULT 1
        CHECK (active IN (0, 1)),
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    FOREIGN KEY (profile_id) REFERENCES sanctuary_profiles(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS lotus_sessions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    profile_id INTEGER NOT NULL,
    session_day TEXT NOT NULL,
    intention_text TEXT NOT NULL DEFAULT ''
        CHECK (length(intention_text) <= 40),
    target_minutes INTEGER NOT NULL DEFAULT 5
        CHECK (target_minutes IN (2, 5, 10, 15, 20)),
    calm_ms INTEGER NOT NULL DEFAULT 0
        CHECK (calm_ms >= 0 AND calm_ms <= 86400000),
    completed INTEGER NOT NULL DEFAULT 0
        CHECK (completed IN (0, 1)),
    scene TEXT NOT NULL DEFAULT 'mist'
        CHECK (scene IN ('mist', 'dawn', 'dusk', 'moonlit')),
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    UNIQUE (profile_id, session_day),
    FOREIGN KEY (profile_id) REFERENCES sanctuary_profiles(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS sound_presets (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    profile_id INTEGER,
    name TEXT NOT NULL
        CHECK (length(trim(name)) > 0 AND length(name) <= 40),
    pad_volume INTEGER NOT NULL DEFAULT 40
        CHECK (pad_volume BETWEEN 0 AND 100),
    water_volume INTEGER NOT NULL DEFAULT 30
        CHECK (water_volume BETWEEN 0 AND 100),
    chime_volume INTEGER NOT NULL DEFAULT 20
        CHECK (chime_volume BETWEEN 0 AND 100),
    is_default INTEGER NOT NULL DEFAULT 0
        CHECK (is_default IN (0, 1)),
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    FOREIGN KEY (profile_id) REFERENCES sanctuary_profiles(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_lotus_sessions_profile_day
    ON lotus_sessions (profile_id, session_day DESC);

CREATE INDEX IF NOT EXISTS idx_daily_intentions_profile_active
    ON daily_intentions (profile_id, active);

CREATE INDEX IF NOT EXISTS idx_sound_presets_profile
    ON sound_presets (profile_id);

CREATE VIEW IF NOT EXISTS v_lotus_progress AS
SELECT
    p.id AS profile_id,
    p.display_name,
    p.days_visited,
    s.session_day,
    s.intention_text,
    s.scene,
    s.target_minutes,
    CAST(s.calm_ms / 60000 AS INTEGER) AS calm_minutes,
    ROUND(MIN(1.0, CAST(s.calm_ms AS REAL) / (s.target_minutes * 60000.0)), 4) AS progress_ratio,
    CASE
        WHEN (CAST(s.calm_ms AS REAL) / (s.target_minutes * 60000.0)) >= 1.0 THEN 'Radiant'
        WHEN (CAST(s.calm_ms AS REAL) / (s.target_minutes * 60000.0)) >= 0.8 THEN 'Full Bloom'
        WHEN (CAST(s.calm_ms AS REAL) / (s.target_minutes * 60000.0)) >= 0.55 THEN 'Blooming'
        WHEN (CAST(s.calm_ms AS REAL) / (s.target_minutes * 60000.0)) >= 0.3 THEN 'Unfurling'
        WHEN (CAST(s.calm_ms AS REAL) / (s.target_minutes * 60000.0)) > 0.001 THEN 'Awakening'
        ELSE 'Resting Bud'
    END AS lotus_stage,
    s.completed,
    c.motion,
    c.theme,
    c.text_density
FROM lotus_sessions s
JOIN sanctuary_profiles p ON p.id = s.profile_id
LEFT JOIN comfort_preferences c ON c.profile_id = p.id;
