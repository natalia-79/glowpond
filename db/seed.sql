-- GlowPond gentle sample data
PRAGMA foreign_keys = ON;

INSERT INTO sanctuary_profiles (id, display_name, preferred_scene, daily_target_minutes, days_visited, last_visit_day, welcomed)
VALUES
    (1, 'Evening Rest', 'mist', 5, 6, '2026-12-20', 1),
    (2, 'Morning Tea', 'dawn', 10, 14, '2026-12-20', 1);

INSERT INTO comfort_preferences (profile_id, motion, theme, text_density, reduce_motion_override)
VALUES
    (1, 'gentle', 'mist', 'standard', 0),
    (2, 'still', 'paper', 'spacious', 1);

INSERT INTO daily_intentions (profile_id, title, is_preset, active)
VALUES
    (1, 'Unwind after work', 1, 1),
    (1, 'Read peacefully', 1, 1),
    (1, 'Breathe and reset', 1, 1),
    (1, 'Evening tea', 1, 1),
    (1, 'Gentle stretch', 1, 1),
    (2, 'Quiet morning pause', 0, 1);

INSERT INTO lotus_sessions (profile_id, session_day, intention_text, target_minutes, calm_ms, completed, scene)
VALUES
    (1, '2026-12-19', 'Unwind after work', 5, 300000, 1, 'dusk'),
    (1, '2026-12-20', 'Evening tea', 5, 180000, 0, 'mist'),
    (2, '2026-12-20', 'Quiet morning pause', 10, 600000, 1, 'dawn');

INSERT INTO sound_presets (profile_id, name, pad_volume, water_volume, chime_volume, is_default)
VALUES
    (NULL, 'Soft Mist Default', 40, 30, 20, 1),
    (NULL, 'Quiet Rain', 15, 50, 0, 0),
    (NULL, 'Moonlit Chimes', 25, 20, 35, 0),
    (NULL, 'Complete Silence', 0, 0, 0, 0);
