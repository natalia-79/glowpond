-- GlowPond migration 003: breath presets, ritual schedules, and breath sessions
PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS breath_presets (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    slug TEXT NOT NULL UNIQUE
        CHECK (length(trim(slug)) > 0 AND length(slug) <= 40),
    name TEXT NOT NULL
        CHECK (length(trim(name)) > 0 AND length(name) <= 60),
    inhale_seconds INTEGER NOT NULL
        CHECK (inhale_seconds BETWEEN 1 AND 30),
    hold_seconds INTEGER NOT NULL DEFAULT 0
        CHECK (hold_seconds BETWEEN 0 AND 30),
    exhale_seconds INTEGER NOT NULL
        CHECK (exhale_seconds BETWEEN 1 AND 30),
    rest_seconds INTEGER NOT NULL DEFAULT 0
        CHECK (rest_seconds BETWEEN 0 AND 30),
    cycles INTEGER NOT NULL DEFAULT 4
        CHECK (cycles BETWEEN 1 AND 30),
    description TEXT NOT NULL DEFAULT ''
        CHECK (length(description) <= 160),
    is_default INTEGER NOT NULL DEFAULT 0
        CHECK (is_default IN (0, 1)),
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

CREATE TABLE IF NOT EXISTS ritual_schedules (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    profile_id INTEGER,
    preset_id INTEGER NOT NULL,
    timezone TEXT NOT NULL DEFAULT 'UTC'
        CHECK (length(trim(timezone)) > 0 AND length(timezone) <= 64),
    ritual_time TEXT NOT NULL DEFAULT '08:00'
        CHECK (ritual_time GLOB '[0-2][0-9]:[0-5][0-9]'),
    quiet_hours_start TEXT NOT NULL DEFAULT '22:00'
        CHECK (quiet_hours_start GLOB '[0-2][0-9]:[0-5][0-9]'),
    quiet_hours_end TEXT NOT NULL DEFAULT '07:00'
        CHECK (quiet_hours_end GLOB '[0-2][0-9]:[0-5][0-9]'),
    enabled INTEGER NOT NULL DEFAULT 1
        CHECK (enabled IN (0, 1)),
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    FOREIGN KEY (profile_id) REFERENCES sanctuary_profiles(id) ON DELETE CASCADE,
    FOREIGN KEY (preset_id) REFERENCES breath_presets(id) ON DELETE RESTRICT
);

CREATE TABLE IF NOT EXISTS ritual_sessions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    profile_id INTEGER,
    preset_id INTEGER NOT NULL,
    schedule_id INTEGER,
    status TEXT NOT NULL DEFAULT 'active'
        CHECK (status IN ('active', 'completed', 'abandoned')),
    cycles_planned INTEGER NOT NULL DEFAULT 1
        CHECK (cycles_planned BETWEEN 1 AND 30),
    cycles_completed INTEGER NOT NULL DEFAULT 0
        CHECK (cycles_completed >= 0),
    mindful_seconds INTEGER NOT NULL DEFAULT 0
        CHECK (mindful_seconds >= 0),
    started_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    completed_at TEXT,
    FOREIGN KEY (profile_id) REFERENCES sanctuary_profiles(id) ON DELETE SET NULL,
    FOREIGN KEY (preset_id) REFERENCES breath_presets(id) ON DELETE RESTRICT,
    FOREIGN KEY (schedule_id) REFERENCES ritual_schedules(id) ON DELETE SET NULL,
    CHECK (cycles_completed <= cycles_planned)
);

CREATE INDEX IF NOT EXISTS idx_breath_presets_default
    ON breath_presets (is_default, slug);

CREATE INDEX IF NOT EXISTS idx_ritual_schedules_profile_enabled
    ON ritual_schedules (profile_id, enabled);

CREATE INDEX IF NOT EXISTS idx_ritual_schedules_preset
    ON ritual_schedules (preset_id);

CREATE INDEX IF NOT EXISTS idx_ritual_sessions_preset_status
    ON ritual_sessions (preset_id, status, started_at DESC);

CREATE INDEX IF NOT EXISTS idx_ritual_sessions_profile_started
    ON ritual_sessions (profile_id, started_at DESC);

INSERT OR IGNORE INTO breath_presets (
    slug, name, inhale_seconds, hold_seconds, exhale_seconds, rest_seconds, cycles, description, is_default
) VALUES
    ('lotus-4-4-6', 'Lotus Breath', 4, 4, 6, 0, 4, 'Breathe in for 4, hold gently for 4, and breathe out slowly for 6.', 1),
    ('box-4-4-4-4', 'Box Breath', 4, 4, 4, 4, 4, 'Even box cadence: inhale, hold, exhale, and rest for 4 seconds each.', 0),
    ('evening-4-7-8', 'Evening Unwind', 4, 7, 8, 0, 4, 'A slower evening rhythm: inhale for 4, hold for 7, exhale for 8.', 0),
    ('soft-ripple-5-5', 'Soft Ripple', 5, 0, 5, 0, 6, 'Equal inhale and exhale of 5 seconds, like a slow ripple across the pond.', 0);
