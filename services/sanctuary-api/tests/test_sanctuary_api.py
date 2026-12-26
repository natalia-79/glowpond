"""Unit and HTTP integration tests for GlowPond Sanctuary Sync API."""

from __future__ import annotations

import json
import pathlib
import sys
import threading
import unittest
import urllib.error
import urllib.request

SERVICE_ROOT = pathlib.Path(__file__).resolve().parents[1]
REPO_ROOT = SERVICE_ROOT.parents[1]
if str(SERVICE_ROOT) not in sys.path:
    sys.path.insert(0, str(SERVICE_ROOT))

from sanctuary_api.db import bootstrap_database, open_connection
from sanctuary_api.models import compute_bloom_stage
from sanctuary_api.repository import SanctuaryRepository
from sanctuary_api.server import SanctuaryHTTPServer


class SanctuaryApiTests(unittest.TestCase):
    def setUp(self) -> None:
        self.conn = open_connection(":memory:")
        bootstrap_database(self.conn, db_dir=REPO_ROOT / "db", seed=True)
        self.repo = SanctuaryRepository(self.conn)
        self.server = SanctuaryHTTPServer(("127.0.0.1", 0), self.repo)
        self.port = self.server.server_address[1]
        self.base_url = f"http://127.0.0.1:{self.port}"
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)
        self.conn.close()

    def _request(
        self,
        method: str,
        path: str,
        body: dict | None = None,
        headers: dict[str, str] | None = None,
    ) -> tuple[int, dict[str, str], dict | None]:
        data = json.dumps(body).encode("utf-8") if body is not None else None
        req_headers = dict(headers or {})
        if body is not None and "Content-Type" not in req_headers:
            req_headers["Content-Type"] = "application/json"
        req = urllib.request.Request(
            f"{self.base_url}{path}",
            data=data,
            headers=req_headers,
            method=method,
        )
        try:
            with urllib.request.urlopen(req, timeout=5) as resp:
                raw = resp.read().decode("utf-8")
                return resp.status, dict(resp.headers.items()), json.loads(raw) if raw else None
        except urllib.error.HTTPError as err:
            raw = err.read().decode("utf-8")
            parsed = json.loads(raw) if raw else None
            return err.code, dict(err.headers.items()), parsed

    def test_bloom_stage_progression(self) -> None:
        self.assertEqual(compute_bloom_stage(0, 5), (0.0, "Resting Bud"))
        self.assertEqual(compute_bloom_stage(30_000, 5), (0.1, "Awakening"))
        self.assertEqual(compute_bloom_stage(120_000, 5), (0.4, "Unfurling"))
        self.assertEqual(compute_bloom_stage(180_000, 5), (0.6, "Blooming"))
        self.assertEqual(compute_bloom_stage(255_000, 5), (0.85, "Full Bloom"))
        self.assertEqual(compute_bloom_stage(360_000, 5), (1.0, "Radiant"))

    def test_health_and_readiness(self) -> None:
        status, _, body = self._request("GET", "/healthz")
        self.assertEqual(status, 200)
        self.assertEqual(body["status"], "ok")

        status, _, body = self._request("GET", "/readyz")
        self.assertEqual(status, 200)
        self.assertEqual(body["status"], "ready")

    def test_list_seeded_profiles_and_summary_view(self) -> None:
        status, _, body = self._request("GET", "/api/v1/profiles")
        self.assertEqual(status, 200)
        self.assertEqual(len(body["profiles"]), 2)
        self.assertEqual(body["profiles"][0]["display_name"], "Evening Rest")
        self.assertEqual(body["profiles"][0]["total_sessions"], 2)

    def test_create_profile_and_update_comfort(self) -> None:
        status, _, created = self._request(
            "POST",
            "/api/v1/profiles",
            {
                "display_name": "Moonlit Pause",
                "preferred_scene": "moonlit",
                "daily_target_minutes": 10,
                "welcomed": True,
            },
        )
        self.assertEqual(status, 201)
        pid = created["id"]
        self.assertEqual(created["comfort"]["motion"], "gentle")

        status, _, comfort = self._request(
            "PUT",
            f"/api/v1/profiles/{pid}/comfort",
            {
                "motion": "still",
                "theme": "contrast",
                "text_density": "spacious",
                "reduce_motion_override": True,
            },
        )
        self.assertEqual(status, 200)
        self.assertEqual(comfort["motion"], "still")
        self.assertTrue(comfort["reduce_motion_override"])

    def test_record_calm_session_accumulates_and_tracks_days_visited(self) -> None:
        status, _, before = self._request("GET", "/api/v1/profiles/1")
        self.assertEqual(status, 200)
        initial_days = before["days_visited"]

        status, _, first = self._request(
            "POST",
            "/api/v1/profiles/1/sessions",
            {
                "session_day": "2026-12-26",
                "calm_ms_delta": 180_000,
                "target_minutes": 5,
                "intention_text": "Quiet dusk breath",
                "scene": "dusk",
            },
        )
        self.assertEqual(status, 200)
        self.assertEqual(first["lotus_stage"], "Blooming")
        self.assertFalse(first["completed"])

        # Same day accumulation reaches Radiant without double-counting days_visited
        status, _, second = self._request(
            "POST",
            "/api/v1/profiles/1/sessions",
            {
                "session_day": "2026-12-26",
                "calm_ms_delta": 150_000,
                "target_minutes": 5,
                "scene": "moonlit",
            },
        )
        self.assertEqual(status, 200)
        self.assertEqual(second["calm_ms"], 330_000)
        self.assertEqual(second["lotus_stage"], "Radiant")
        self.assertTrue(second["completed"])

        status, _, after = self._request("GET", "/api/v1/profiles/1")
        self.assertEqual(after["days_visited"], initial_days + 1)

    def test_reflections_crud_and_validation(self) -> None:
        status, _, created = self._request(
            "POST",
            "/api/v1/profiles/1/reflections",
            {
                "session_day": "2026-12-26",
                "mood_tag": "grounded",
                "note_text": "Five slow breaths by the water eased my shoulders.",
            },
        )
        self.assertEqual(status, 201)
        self.assertEqual(created["mood_tag"], "grounded")

        status, _, listed = self._request("GET", "/api/v1/profiles/1/reflections")
        self.assertEqual(status, 200)
        self.assertEqual(len(listed["reflections"]), 1)

        status, _, err = self._request(
            "POST",
            "/api/v1/profiles/1/reflections",
            {"session_day": "2026-12-26", "mood_tag": "invalid", "note_text": "Test"},
        )
        self.assertEqual(status, 400)
        self.assertIn("mood_tag", err["error"])

    def test_cross_device_sync_and_etag_304(self) -> None:
        status, headers, first = self._request(
            "POST",
            "/api/v1/profiles/1/sync",
            {"device_id": "ios-ipad-01", "platform": "ios", "client_revision": 3},
        )
        self.assertEqual(status, 200)
        self.assertFalse(first["unchanged"])
        self.assertIsNotNone(first["snapshot"])
        etag = headers["ETag"]

        status, _, empty = self._request(
            "POST",
            "/api/v1/profiles/1/sync",
            {"device_id": "ios-ipad-01", "platform": "ios", "client_revision": 4},
            headers={"If-None-Match": etag},
        )
        self.assertEqual(status, 304)
        self.assertIsNone(empty)

        # Mutate state and confirm hash changes
        self._request(
            "POST",
            "/api/v1/profiles/1/reflections",
            {"session_day": "2026-12-26", "mood_tag": "quiet", "note_text": "Soft rain."},
        )
        status, headers2, second = self._request(
            "POST",
            "/api/v1/profiles/1/sync",
            {"device_id": "ios-ipad-01", "platform": "ios", "client_revision": 5},
            headers={"If-None-Match": etag},
        )
        self.assertEqual(status, 200)
        self.assertNotEqual(headers2["ETag"], etag)
        self.assertFalse(second["unchanged"])

    def test_export_and_sound_presets_and_not_found(self) -> None:
        status, headers, doc = self._request("GET", "/api/v1/profiles/1/export")
        self.assertEqual(status, 200)
        self.assertEqual(doc["schema_version"], "glowpond.sanctuary.v1")
        self.assertIn("attachment;", headers["Content-Disposition"])

        status, _, presets = self._request("GET", "/api/v1/sound-presets")
        self.assertEqual(status, 200)
        self.assertGreaterEqual(len(presets["presets"]), 4)

        status, _, err = self._request("GET", "/api/v1/profiles/999")
        self.assertEqual(status, 404)
        self.assertIn("not found", err["error"])


if __name__ == "__main__":
    unittest.main()
