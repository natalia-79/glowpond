-- GlowPond migration 004: soundscape presets, chime sequence rules, and ambient listening telemetry
PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS soundscape_presets (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    slug TEXT NOT NULL UNIQUE
        CHECK (length(trim(slug)) > 0 AND length(slug) <= 40),
    name TEXT NOT NULL
        CHECK (length(trim(name)) > 0 AND length(name) <= 60),
    scale_name TEXT NOT NULL
        CHECK (length(trim(scale_name)) > 0 AND length(scale_name) <= 60),
    bpm INTEGER NOT NULL
        CHECK (bpm BETWEEN 30 AND 90),
    reverb_decay_s REAL NOT NULL
        CHECK (reverb_decay_s > 0 AND reverb_decay_s <= 12),
    water_level REAL NOT NULL DEFAULT 0.2
        CHECK (water_level BETWEEN 0 AND 1),
    chime_brightness REAL NOT NULL DEFAULT 0.4
        CHECK (chime_brightness BETWEEN 0 AND 1),
    mood_tags TEXT NOT NULL DEFAULT ''
        CHECK (length(mood_tags) <= 160),
    description TEXT NOT NULL DEFAULT ''
        CHECK (length(description) <= 240),
    is_default INTEGER NOT NULL DEFAULT 0
        CHECK (is_default IN (0, 1)),
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now'))
);

CREATE TABLE IF NOT EXISTS chime_sequence_rules (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    preset_id INTEGER NOT NULL,
    breath_cadence_seconds INTEGER NOT NULL DEFAULT 12
        CHECK (breath_cadence_seconds BETWEEN 4 AND 30),
    min_duration_seconds INTEGER NOT NULL DEFAULT 30
        CHECK (min_duration_seconds BETWEEN 5 AND 1800),
    max_duration_seconds INTEGER NOT NULL DEFAULT 600
        CHECK (max_duration_seconds BETWEEN 5 AND 1800),
    pattern TEXT NOT NULL DEFAULT 'pentatonic-lotus'
        CHECK (length(trim(pattern)) > 0 AND length(pattern) <= 40),
    enabled INTEGER NOT NULL DEFAULT 1
        CHECK (enabled IN (0, 1)),
    created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    FOREIGN KEY (preset_id) REFERENCES soundscape_presets(id) ON DELETE CASCADE,
    CHECK (min_duration_seconds <= max_duration_seconds)
);

CREATE TABLE IF NOT EXISTS ambient_listening_sessions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    profile_id INTEGER,
    preset_id INTEGER NOT NULL,
    duration_seconds INTEGER NOT NULL DEFAULT 60
        CHECK (duration_seconds BETWEEN 1 AND 7200),
    completed INTEGER NOT NULL DEFAULT 1
        CHECK (completed IN (0, 1)),
    notes TEXT NOT NULL DEFAULT ''
        CHECK (length(notes) <= 160),
    started_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%SZ', 'now')),
    completed_at TEXT,
    FOREIGN KEY (profile_id) REFERENCES sanctuary_profiles(id) ON DELETE SET NULL,
    FOREIGN KEY (preset_id) REFERENCES soundscape_presets(id) ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS idx_soundscape_presets_default
    ON soundscape_presets (is_default, slug);

CREATE INDEX IF NOT EXISTS idx_chime_sequence_rules_preset
    ON chime_sequence_rules (preset_id, enabled);

CREATE INDEX IF NOT EXISTS idx_ambient_listening_sessions_preset
    ON ambient_listening_sessions (preset_id, started_at DESC);

CREATE INDEX IF NOT EXISTS idx_ambient_listening_sessions_profile
    ON ambient_listening_sessions (profile_id, started_at DESC);

CREATE VIEW IF NOT EXISTS v_soundscape_popularity AS
SELECT
    p.slug,
    p.name,
    p.scale_name,
    p.bpm,
    COUNT(s.id) AS session_count,
    COALESCE(SUM(s.duration_seconds), 0) AS total_listen_seconds,
    COALESCE(SUM(CASE WHEN s.completed = 1 THEN 1 ELSE 0 END), 0) AS completed_sessions
FROM soundscape_presets p
LEFT JOIN ambient_listening_sessions s ON s.preset_id = p.id
GROUP BY p.id, p.slug, p.name, p.scale_name, p.bpm;

INSERT OR IGNORE INTO soundscape_presets (
    slug, name, scale_name, bpm, reverb_decay_s, water_level, chime_brightness, mood_tags, description, is_default
) VALUES
    ('morning-mist', 'Morning Mist', 'C Major Pentatonic', 52, 2.8, 0.22, 0.45, 'mist,dawn,gentle,lotus', 'Soft C-major pentatonic lotus chimes floating over slow early-morning pond ripples.', 1),
    ('koi-lantern', 'Koi Lantern', 'D Minor Pentatonic', 46, 3.4, 0.18, 0.35, 'dusk,lantern,warm,unwinding', 'Warm amber bell overtones in D-minor pentatonic for quiet evening lantern reflections.', 0),
    ('rain-on-lilypad', 'Rain on Lilypad', 'G Major Pentatonic', 58, 2.1, 0.36, 0.55, 'rain,lilypad,steady,focus', 'Light droplet-like high pentatonic chimes woven into a steady rain-on-water bed.', 0),
    ('twilight-bells', 'Twilight Bells', 'A Minor Pentatonic', 42, 4.2, 0.14, 0.28, 'moonlit,stillness,evening,deep-rest', 'Low resonant temple bells with long gentle decay for moonlit stillness.', 0);

INSERT OR IGNORE INTO chime_sequence_rules (
    preset_id, breath_cadence_seconds, min_duration_seconds, max_duration_seconds, pattern, enabled
)
SELECT id, 12, 30, 600, 'pentatonic-lotus', 1 FROM soundscape_presets WHERE slug = 'morning-mist';

INSERT OR IGNORE INTO chime_sequence_rules (
    preset_id, breath_cadence_seconds, min_duration_seconds, max_duration_seconds, pattern, enabled
)
SELECT id, 10, 30, 900, 'pentatonic-lotus', 1 FROM soundscape_presets WHERE slug = 'koi-lantern';

INSERT OR IGNORE INTO chime_sequence_rules (
    preset_id, breath_cadence_seconds, min_duration_seconds, max_duration_seconds, pattern, enabled
)
SELECT id, 8, 20, 480, 'rain-ripple', 1 FROM soundscape_presets WHERE slug = 'rain-on-lilypad';

INSERT OR IGNORE INTO chime_sequence_rules (
    preset_id, breath_cadence_seconds, min_duration_seconds, max_duration_seconds, pattern, enabled
)
SELECT id, 14, 45, 1200, 'temple-decay', 1 FROM soundscape_presets WHERE slug = 'twilight-bells';
