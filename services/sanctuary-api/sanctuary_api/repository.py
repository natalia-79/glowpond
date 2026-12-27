"""SQLite repository for GlowPond sanctuary profiles, sessions, reflections, and sync."""

from __future__ import annotations

import hashlib
import json
import sqlite3
import threading
from datetime import datetime, timezone
from typing import Any

from .idempotency import DEFAULT_TTL_SECONDS, IdempotencyStore
from .models import (
    MAX_CALM_MS_PER_DAY,
    NotFoundError,
    VALID_DENSITIES,
    VALID_MOODS,
    VALID_MOTIONS,
    VALID_PLATFORMS,
    VALID_SCENES,
    VALID_TARGETS,
    VALID_THEMES,
    ValidationError,
    compute_bloom_stage,
    require_bool_int,
    require_choice,
    require_day,
    require_text,
)


def _utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


class SanctuaryRepository:
    """Thread-safe SQLite data access layer for GlowPond sanctuary state."""

    def __init__(
        self,
        conn: sqlite3.Connection,
        *,
        idempotency_ttl_seconds: int = DEFAULT_TTL_SECONDS,
    ) -> None:
        self._conn = conn
        self._lock = threading.RLock()
        self.idempotency = IdempotencyStore(
            conn, self._lock, ttl_seconds=idempotency_ttl_seconds
        )

    def ping(self) -> bool:
        with self._lock:
            row = self._conn.execute("SELECT 1").fetchone()
            return bool(row and row[0] == 1)

    def _ensure_profile(self, profile_id: int) -> sqlite3.Row:
        row = self._conn.execute(
            "SELECT * FROM sanctuary_profiles WHERE id = ?",
            (profile_id,),
        ).fetchone()
        if row is None:
            raise NotFoundError(f"Profile {profile_id} not found")
        return row

    def list_profiles(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT
                    p.id,
                    p.display_name,
                    p.preferred_scene,
                    p.daily_target_minutes,
                    p.days_visited,
                    p.last_visit_day,
                    p.welcomed,
                    p.created_at,
                    p.updated_at,
                    s.total_sessions,
                    s.completed_sessions,
                    s.total_calm_minutes,
                    s.avg_progress_ratio,
                    s.reflection_count,
                    s.latest_session_day
                FROM sanctuary_profiles p
                LEFT JOIN v_weekly_sanctuary_summary s ON s.profile_id = p.id
                ORDER BY p.id ASC
                """
            ).fetchall()
            return [dict(r) for r in rows]

    def create_profile(self, payload: dict[str, Any]) -> dict[str, Any]:
        display_name = require_text(payload.get("display_name", "Guest"), "display_name", 60)
        preferred_scene = require_choice(
            payload.get("preferred_scene", "mist"), VALID_SCENES, "preferred_scene"
        )
        daily_target = require_choice(
            payload.get("daily_target_minutes", 5), VALID_TARGETS, "daily_target_minutes"
        )
        welcomed = require_bool_int(payload.get("welcomed", False), "welcomed")
        now = _utc_now()

        with self._lock:
            cur = self._conn.execute(
                """
                INSERT INTO sanctuary_profiles (
                    display_name, preferred_scene, daily_target_minutes, welcomed, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?)
                """,
                (display_name, preferred_scene, daily_target, welcomed, now, now),
            )
            profile_id = int(cur.lastrowid)
            self._conn.execute(
                """
                INSERT INTO comfort_preferences (
                    profile_id, motion, theme, text_density, reduce_motion_override, updated_at
                ) VALUES (?, 'gentle', 'mist', 'standard', 0, ?)
                """,
                (profile_id, now),
            )
            self._conn.commit()
            return self.get_profile(profile_id)

    def get_profile(self, profile_id: int) -> dict[str, Any]:
        with self._lock:
            profile = dict(self._ensure_profile(profile_id))
            comfort_row = self._conn.execute(
                """
                SELECT motion, theme, text_density, reduce_motion_override, updated_at
                FROM comfort_preferences
                WHERE profile_id = ?
                """,
                (profile_id,),
            ).fetchone()
            intentions = [
                dict(r)
                for r in self._conn.execute(
                    """
                    SELECT id, title, is_preset, active, created_at
                    FROM daily_intentions
                    WHERE profile_id = ? AND active = 1
                    ORDER BY is_preset DESC, id ASC
                    """,
                    (profile_id,),
                ).fetchall()
            ]
            summary_row = self._conn.execute(
                "SELECT * FROM v_weekly_sanctuary_summary WHERE profile_id = ?",
                (profile_id,),
            ).fetchone()
            latest_progress = self._conn.execute(
                """
                SELECT session_day, intention_text, scene, target_minutes, calm_minutes,
                       progress_ratio, lotus_stage, completed
                FROM v_lotus_progress
                WHERE profile_id = ?
                ORDER BY session_day DESC
                LIMIT 1
                """,
                (profile_id,),
            ).fetchone()

            profile["welcomed"] = bool(profile["welcomed"])
            profile["comfort"] = dict(comfort_row) if comfort_row else {
                "motion": "gentle",
                "theme": "mist",
                "text_density": "standard",
                "reduce_motion_override": 0,
            }
            profile["comfort"]["reduce_motion_override"] = bool(
                profile["comfort"]["reduce_motion_override"]
            )
            profile["intentions"] = intentions
            profile["summary"] = dict(summary_row) if summary_row else None
            profile["latest_progress"] = dict(latest_progress) if latest_progress else None
            return profile

    def update_comfort(self, profile_id: int, payload: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            self._ensure_profile(profile_id)
            current = self._conn.execute(
                "SELECT * FROM comfort_preferences WHERE profile_id = ?",
                (profile_id,),
            ).fetchone()
            motion = require_choice(
                payload.get("motion", current["motion"] if current else "gentle"),
                VALID_MOTIONS,
                "motion",
            )
            theme = require_choice(
                payload.get("theme", current["theme"] if current else "mist"),
                VALID_THEMES,
                "theme",
            )
            density = require_choice(
                payload.get("text_density", current["text_density"] if current else "standard"),
                VALID_DENSITIES,
                "text_density",
            )
            reduce_override = require_bool_int(
                payload.get(
                    "reduce_motion_override",
                    current["reduce_motion_override"] if current else 0,
                ),
                "reduce_motion_override",
            )
            now = _utc_now()
            self._conn.execute(
                """
                INSERT INTO comfort_preferences (
                    profile_id, motion, theme, text_density, reduce_motion_override, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(profile_id) DO UPDATE SET
                    motion = excluded.motion,
                    theme = excluded.theme,
                    text_density = excluded.text_density,
                    reduce_motion_override = excluded.reduce_motion_override,
                    updated_at = excluded.updated_at
                """,
                (profile_id, motion, theme, density, reduce_override, now),
            )
            self._conn.execute(
                "UPDATE sanctuary_profiles SET updated_at = ? WHERE id = ?",
                (now, profile_id),
            )
            self._conn.commit()
            return {
                "profile_id": profile_id,
                "motion": motion,
                "theme": theme,
                "text_density": density,
                "reduce_motion_override": bool(reduce_override),
                "updated_at": now,
            }

    def list_sessions(self, profile_id: int, limit: int = 30) -> list[dict[str, Any]]:
        safe_limit = max(1, min(limit, 90))
        with self._lock:
            self._ensure_profile(profile_id)
            rows = self._conn.execute(
                """
                SELECT id, profile_id, session_day, intention_text, target_minutes,
                       calm_ms, completed, scene, created_at, updated_at
                FROM lotus_sessions
                WHERE profile_id = ?
                ORDER BY session_day DESC
                LIMIT ?
                """,
                (profile_id, safe_limit),
            ).fetchall()
            result = []
            for row in rows:
                item = dict(row)
                ratio, stage = compute_bloom_stage(item["calm_ms"], item["target_minutes"])
                item["progress_ratio"] = ratio
                item["lotus_stage"] = stage
                item["completed"] = bool(item["completed"])
                result.append(item)
            return result

    def record_calm_session(self, profile_id: int, payload: dict[str, Any]) -> dict[str, Any]:
        session_day = require_day(payload.get("session_day"), "session_day")
        calm_ms_delta = payload.get("calm_ms_delta")
        if not isinstance(calm_ms_delta, int) or isinstance(calm_ms_delta, bool) or calm_ms_delta < 0:
            raise ValidationError("calm_ms_delta must be a non-negative integer")
        if calm_ms_delta > MAX_CALM_MS_PER_DAY:
            raise ValidationError("calm_ms_delta exceeds 24 hours")

        intention_text = require_text(
            payload.get("intention_text", ""), "intention_text", 40, allow_empty=True
        )

        with self._lock:
            profile = self._ensure_profile(profile_id)
            target_minutes = require_choice(
                payload.get("target_minutes", profile["daily_target_minutes"]),
                VALID_TARGETS,
                "target_minutes",
            )
            scene = require_choice(
                payload.get("scene", profile["preferred_scene"]),
                VALID_SCENES,
                "scene",
            )
            now = _utc_now()

            existing = self._conn.execute(
                """
                SELECT id, calm_ms, intention_text
                FROM lotus_sessions
                WHERE profile_id = ? AND session_day = ?
                """,
                (profile_id, session_day),
            ).fetchone()

            if existing is None:
                total_ms = min(MAX_CALM_MS_PER_DAY, calm_ms_delta)
                completed = 1 if total_ms >= target_minutes * 60_000 else 0
                self._conn.execute(
                    """
                    INSERT INTO lotus_sessions (
                        profile_id, session_day, intention_text, target_minutes,
                        calm_ms, completed, scene, created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        profile_id,
                        session_day,
                        intention_text,
                        target_minutes,
                        total_ms,
                        completed,
                        scene,
                        now,
                        now,
                    ),
                )
                if profile["last_visit_day"] != session_day:
                    self._conn.execute(
                        """
                        UPDATE sanctuary_profiles
                        SET days_visited = days_visited + 1,
                            last_visit_day = ?,
                            preferred_scene = ?,
                            updated_at = ?
                        WHERE id = ?
                        """,
                        (session_day, scene, now, profile_id),
                    )
            else:
                total_ms = min(MAX_CALM_MS_PER_DAY, int(existing["calm_ms"]) + calm_ms_delta)
                final_intention = intention_text or existing["intention_text"]
                completed = 1 if total_ms >= target_minutes * 60_000 else 0
                self._conn.execute(
                    """
                    UPDATE lotus_sessions
                    SET intention_text = ?,
                        target_minutes = ?,
                        calm_ms = ?,
                        completed = ?,
                        scene = ?,
                        updated_at = ?
                    WHERE id = ?
                    """,
                    (final_intention, target_minutes, total_ms, completed, scene, now, existing["id"]),
                )
                self._conn.execute(
                    "UPDATE sanctuary_profiles SET preferred_scene = ?, updated_at = ? WHERE id = ?",
                    (scene, now, profile_id),
                )

            self._conn.commit()
            row = self._conn.execute(
                """
                SELECT id, profile_id, session_day, intention_text, target_minutes,
                       calm_ms, completed, scene, created_at, updated_at
                FROM lotus_sessions
                WHERE profile_id = ? AND session_day = ?
                """,
                (profile_id, session_day),
            ).fetchone()
            item = dict(row)
            ratio, stage = compute_bloom_stage(item["calm_ms"], item["target_minutes"])
            item["progress_ratio"] = ratio
            item["lotus_stage"] = stage
            item["completed"] = bool(item["completed"])
            return item

    def list_reflections(self, profile_id: int, limit: int = 20) -> list[dict[str, Any]]:
        safe_limit = max(1, min(limit, 100))
        with self._lock:
            self._ensure_profile(profile_id)
            rows = self._conn.execute(
                """
                SELECT id, profile_id, session_day, mood_tag, note_text, created_at
                FROM reflection_notes
                WHERE profile_id = ?
                ORDER BY session_day DESC, id DESC
                LIMIT ?
                """,
                (profile_id, safe_limit),
            ).fetchall()
            return [dict(r) for r in rows]

    def add_reflection(self, profile_id: int, payload: dict[str, Any]) -> dict[str, Any]:
        session_day = require_day(payload.get("session_day"), "session_day")
        mood_tag = require_choice(payload.get("mood_tag", "calm"), VALID_MOODS, "mood_tag")
        note_text = require_text(payload.get("note_text"), "note_text", 280)
        now = _utc_now()

        with self._lock:
            self._ensure_profile(profile_id)
            cur = self._conn.execute(
                """
                INSERT INTO reflection_notes (profile_id, session_day, mood_tag, note_text, created_at)
                VALUES (?, ?, ?, ?, ?)
                """,
                (profile_id, session_day, mood_tag, note_text, now),
            )
            self._conn.commit()
            row = self._conn.execute(
                """
                SELECT id, profile_id, session_day, mood_tag, note_text, created_at
                FROM reflection_notes
                WHERE id = ?
                """,
                (int(cur.lastrowid),),
            ).fetchone()
            return dict(row)

    def list_sound_presets(self, profile_id: int | None = None) -> list[dict[str, Any]]:
        with self._lock:
            if profile_id is None:
                rows = self._conn.execute(
                    """
                    SELECT id, profile_id, name, pad_volume, water_volume, chime_volume, is_default
                    FROM sound_presets
                    WHERE profile_id IS NULL
                    ORDER BY is_default DESC, id ASC
                    """
                ).fetchall()
            else:
                self._ensure_profile(profile_id)
                rows = self._conn.execute(
                    """
                    SELECT id, profile_id, name, pad_volume, water_volume, chime_volume, is_default
                    FROM sound_presets
                    WHERE profile_id IS NULL OR profile_id = ?
                    ORDER BY is_default DESC, id ASC
                    """,
                    (profile_id,),
                ).fetchall()
            items = []
            for row in rows:
                entry = dict(row)
                entry["is_default"] = bool(entry["is_default"])
                items.append(entry)
            return items

    def export_profile_json(self, profile_id: int) -> dict[str, Any]:
        with self._lock:
            profile = self.get_profile(profile_id)
            sessions = self.list_sessions(profile_id, limit=90)
            reflections = self.list_reflections(profile_id, limit=100)
            sound_presets = self.list_sound_presets(profile_id)
            return {
                "schema_version": "glowpond.sanctuary.v1",
                "profile": profile,
                "sessions": sessions,
                "reflections": reflections,
                "sound_presets": sound_presets,
            }

    def sync_snapshot(
        self,
        profile_id: int,
        payload: dict[str, Any],
        if_none_match: str | None = None,
    ) -> tuple[dict[str, Any], bool]:
        device_id = require_text(payload.get("device_id"), "device_id", 80)
        platform = require_choice(payload.get("platform"), VALID_PLATFORMS, "platform")
        client_revision = payload.get("client_revision", 0)
        if (
            not isinstance(client_revision, int)
            or isinstance(client_revision, bool)
            or client_revision < 0
        ):
            raise ValidationError("client_revision must be a non-negative integer")

        with self._lock:
            snapshot = self.export_profile_json(profile_id)
            canonical = json.dumps(snapshot, sort_keys=True, separators=(",", ":")).encode("utf-8")
            state_hash = hashlib.sha256(canonical).hexdigest()
            now = _utc_now()

            self._conn.execute(
                """
                INSERT INTO sync_checkpoints (
                    profile_id, device_id, platform, client_revision, state_hash, last_synced_at
                ) VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(profile_id, device_id) DO UPDATE SET
                    platform = excluded.platform,
                    client_revision = MAX(sync_checkpoints.client_revision, excluded.client_revision),
                    state_hash = excluded.state_hash,
                    last_synced_at = excluded.last_synced_at
                """,
                (profile_id, device_id, platform, client_revision, state_hash, now),
            )
            self._conn.commit()
            checkpoint = dict(
                self._conn.execute(
                    """
                    SELECT profile_id, device_id, platform, client_revision, state_hash, last_synced_at
                    FROM sync_checkpoints
                    WHERE profile_id = ? AND device_id = ?
                    """,
                    (profile_id, device_id),
                ).fetchone()
            )

            expected_tag = (if_none_match or "").strip().strip('"')
            unchanged = bool(expected_tag and expected_tag == state_hash)
            return (
                {
                    "state_hash": state_hash,
                    "unchanged": unchanged,
                    "checkpoint": checkpoint,
                    "snapshot": None if unchanged else snapshot,
                },
                unchanged,
            )
