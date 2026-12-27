"""Tests for Idempotency-Key handling in the Sanctuary Sync API."""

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
from sanctuary_api.idempotency import (
    IdempotencyConflictError,
    IdempotencyKeyError,
    IdempotencyMismatchError,
    IdempotencyStore,
    Reservation,
    StoredResponse,
    request_fingerprint,
    validate_key,
)
from sanctuary_api.repository import SanctuaryRepository
from sanctuary_api.server import SanctuaryHTTPServer


class FakeClock:
    def __init__(self, start: float = 1_800_000_000.0) -> None:
        self.now = start

    def __call__(self) -> float:
        return self.now

    def advance(self, seconds: float) -> None:
        self.now += seconds


class IdempotencyStoreTests(unittest.TestCase):
    def setUp(self) -> None:
        self.conn = open_connection(":memory:")
        bootstrap_database(self.conn, db_dir=REPO_ROOT / "db", seed=True)
        self.clock = FakeClock()
        self.store = IdempotencyStore(
            self.conn, threading.RLock(), ttl_seconds=3600, lease_seconds=60, clock=self.clock
        )

    def tearDown(self) -> None:
        self.conn.close()

    def test_migration_creates_idempotency_table(self) -> None:
        columns = {row[1] for row in self.conn.execute("PRAGMA table_info(idempotency_keys)")}
        self.assertTrue(
            {"idempotency_key", "request_fingerprint", "state", "response_status", "expires_at"}
            <= columns
        )

    def test_key_validation(self) -> None:
        self.assertEqual(validate_key("  abc-123  "), "abc-123")
        for bad in ("", "   ", "has space", "tab\tkey", "x" * 256, "caf\u00e9"):
            with self.assertRaises(IdempotencyKeyError, msg=bad):
                validate_key(bad)

    def test_fingerprint_ignores_json_key_order(self) -> None:
        a = request_fingerprint("POST", "/p", {"b": 2, "a": 1})
        b = request_fingerprint("post", "/p", {"a": 1, "b": 2})
        self.assertEqual(a, b)
        self.assertNotEqual(a, request_fingerprint("PUT", "/p", {"a": 1, "b": 2}))
        self.assertNotEqual(a, request_fingerprint("POST", "/q", {"a": 1, "b": 2}))
        self.assertNotEqual(a, request_fingerprint("POST", "/p", {"a": 1, "b": 3}))

    def test_completed_key_replays_stored_response(self) -> None:
        fp = request_fingerprint("POST", "/p", {"x": 1})
        reservation = self.store.begin("k1", fp)
        self.assertIsInstance(reservation, Reservation)
        self.store.complete(reservation, 201, '{"id":7}', {"ETag": '"abc"'})

        replay = self.store.begin("k1", fp)
        self.assertIsInstance(replay, StoredResponse)
        self.assertEqual(replay.status, 201)
        self.assertEqual(json.loads(replay.body), {"id": 7})
        self.assertEqual(replay.headers, {"ETag": '"abc"'})

    def test_in_flight_key_conflicts_until_lease_expires(self) -> None:
        fp = request_fingerprint("POST", "/p", {"x": 1})
        self.store.begin("k2", fp)
        with self.assertRaises(IdempotencyConflictError):
            self.store.begin("k2", fp)
        with self.assertRaises(IdempotencyConflictError):
            self.store.begin("k2", request_fingerprint("POST", "/p", {"x": 2}))

        self.clock.advance(61)
        takeover = self.store.begin("k2", fp)
        self.assertIsInstance(takeover, Reservation)

    def test_reused_key_with_different_request_is_rejected(self) -> None:
        reservation = self.store.begin("k3", request_fingerprint("POST", "/p", {"x": 1}))
        self.store.complete(reservation, 200, "{}")
        with self.assertRaises(IdempotencyMismatchError):
            self.store.begin("k3", request_fingerprint("POST", "/p", {"x": 2}))

    def test_aborted_reservation_can_be_retried(self) -> None:
        fp = request_fingerprint("POST", "/p", {"x": 1})
        reservation = self.store.begin("k4", fp)
        self.store.abort(reservation)
        self.assertEqual(self.store.count(), 0)
        self.assertIsInstance(self.store.begin("k4", fp), Reservation)

    def test_expired_keys_are_purged_and_reusable(self) -> None:
        fp = request_fingerprint("POST", "/p", {"x": 1})
        reservation = self.store.begin("k5", fp)
        self.store.complete(reservation, 200, "{}")
        self.clock.advance(3599)
        self.assertEqual(self.store.purge_expired(), 0)

        self.clock.advance(2)
        self.assertEqual(self.store.purge_expired(), 1)
        # After expiry the same key may be used for a different request.
        self.assertIsInstance(
            self.store.begin("k5", request_fingerprint("POST", "/p", {"x": 99})), Reservation
        )


class IdempotencyHttpTests(unittest.TestCase):
    def setUp(self) -> None:
        self.conn = open_connection(":memory:")
        bootstrap_database(self.conn, db_dir=REPO_ROOT / "db", seed=True)
        self.repo = SanctuaryRepository(self.conn)
        self.server = SanctuaryHTTPServer(("127.0.0.1", 0), self.repo)
        self.base_url = f"http://127.0.0.1:{self.server.server_address[1]}"
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)
        self.conn.close()

    def _request(self, method, path, body=None, headers=None):
        data = json.dumps(body).encode("utf-8") if body is not None else None
        req_headers = dict(headers or {})
        if body is not None:
            req_headers.setdefault("Content-Type", "application/json")
        req = urllib.request.Request(
            f"{self.base_url}{path}", data=data, headers=req_headers, method=method
        )
        try:
            with urllib.request.urlopen(req, timeout=5) as resp:
                raw = resp.read().decode("utf-8")
                return resp.status, {k.lower(): v for k, v in resp.headers.items()}, json.loads(raw) if raw else None
        except urllib.error.HTTPError as err:
            raw = err.read().decode("utf-8")
            return err.code, {k.lower(): v for k, v in err.headers.items()}, json.loads(raw) if raw else None

    def _calm_ms(self, day: str) -> int:
        row = self.conn.execute(
            "SELECT calm_ms FROM lotus_sessions WHERE profile_id = 1 AND session_day = ?", (day,)
        ).fetchone()
        return int(row[0]) if row else 0

    def test_calm_time_retry_does_not_double_count(self) -> None:
        payload = {"session_day": "2026-12-27", "calm_ms_delta": 60_000}
        headers = {"Idempotency-Key": "calm-ios-0001"}
        status, first_headers, first = self._request("POST", "/api/v1/profiles/1/sessions", payload, headers)
        self.assertEqual(status, 200)
        self.assertNotIn("idempotency-replayed", first_headers)

        status, replay_headers, replay = self._request("POST", "/api/v1/profiles/1/sessions", payload, headers)
        self.assertEqual(status, 200)
        self.assertEqual(replay_headers.get("idempotency-replayed"), "true")
        self.assertEqual(replay, first)
        self.assertEqual(self._calm_ms("2026-12-27"), 60_000)

        # Without a key the write is applied again, as before.
        self._request("POST", "/api/v1/profiles/1/sessions", payload)
        self.assertEqual(self._calm_ms("2026-12-27"), 120_000)

    def test_reflection_retry_does_not_duplicate_note(self) -> None:
        payload = {"session_day": "2026-12-27", "mood_tag": "quiet", "note_text": "Still water."}
        headers = {"Idempotency-Key": "reflection-android-0001"}
        status, _, first = self._request("POST", "/api/v1/profiles/1/reflections", payload, headers)
        self.assertEqual(status, 201)
        status, replay_headers, replay = self._request("POST", "/api/v1/profiles/1/reflections", payload, headers)
        self.assertEqual(status, 201)
        self.assertEqual(replay_headers.get("idempotency-replayed"), "true")
        self.assertEqual(replay["id"], first["id"])

        _, _, listed = self._request("GET", "/api/v1/profiles/1/reflections")
        self.assertEqual(len(listed["reflections"]), 1)

    def test_same_payload_with_reordered_keys_replays(self) -> None:
        headers = {"Idempotency-Key": "reorder-1", "Content-Type": "application/json"}
        self._request("POST", "/api/v1/profiles/1/sessions", {"session_day": "2026-12-27", "calm_ms_delta": 1000}, headers)
        status, replay_headers, _ = self._request(
            "POST", "/api/v1/profiles/1/sessions", {"calm_ms_delta": 1000, "session_day": "2026-12-27"}, headers
        )
        self.assertEqual(status, 200)
        self.assertEqual(replay_headers.get("idempotency-replayed"), "true")
        self.assertEqual(self._calm_ms("2026-12-27"), 1000)

    def test_key_reuse_with_different_payload_returns_422(self) -> None:
        headers = {"Idempotency-Key": "reuse-1"}
        self._request("POST", "/api/v1/profiles/1/sessions", {"session_day": "2026-12-27", "calm_ms_delta": 1000}, headers)
        status, _, err = self._request(
            "POST", "/api/v1/profiles/1/sessions", {"session_day": "2026-12-27", "calm_ms_delta": 2000}, headers
        )
        self.assertEqual(status, 422)
        self.assertIn("different request", err["error"])

        status, _, _ = self._request(
            "POST", "/api/v1/profiles/1/reflections", {"session_day": "2026-12-27", "note_text": "Elsewhere"}, headers
        )
        self.assertEqual(status, 422)
        self.assertEqual(self._calm_ms("2026-12-27"), 1000)

    def test_in_flight_key_returns_409(self) -> None:
        payload = {"session_day": "2026-12-27", "calm_ms_delta": 1000}
        fp = request_fingerprint("POST", "/api/v1/profiles/1/sessions", payload)
        self.repo.idempotency.begin("busy-1", fp)
        status, _, err = self._request(
            "POST", "/api/v1/profiles/1/sessions", payload, {"Idempotency-Key": "busy-1"}
        )
        self.assertEqual(status, 409)
        self.assertIn("still being processed", err["error"])
        self.assertEqual(self._calm_ms("2026-12-27"), 0)

    def test_invalid_key_returns_400(self) -> None:
        status, _, err = self._request(
            "POST",
            "/api/v1/profiles/1/sessions",
            {"session_day": "2026-12-27", "calm_ms_delta": 1000},
            {"Idempotency-Key": "bad key"},
        )
        self.assertEqual(status, 400)
        self.assertIn("Idempotency-Key", err["error"])
        self.assertEqual(self._calm_ms("2026-12-27"), 0)

    def test_validation_error_is_stored_and_replayed(self) -> None:
        headers = {"Idempotency-Key": "invalid-note"}
        payload = {"session_day": "2026-12-27", "mood_tag": "nope", "note_text": "x"}
        status, _, err = self._request("POST", "/api/v1/profiles/1/reflections", payload, headers)
        self.assertEqual(status, 400)
        status, replay_headers, replay = self._request("POST", "/api/v1/profiles/1/reflections", payload, headers)
        self.assertEqual(status, 400)
        self.assertEqual(replay_headers.get("idempotency-replayed"), "true")
        self.assertEqual(replay, err)

    def test_profile_creation_and_comfort_update_are_keyed(self) -> None:
        headers = {"Idempotency-Key": "profile-1"}
        status, _, created = self._request("POST", "/api/v1/profiles", {"display_name": "Dawn"}, headers)
        self.assertEqual(status, 201)
        status, replay_headers, again = self._request("POST", "/api/v1/profiles", {"display_name": "Dawn"}, headers)
        self.assertEqual(status, 201)
        self.assertEqual(replay_headers.get("idempotency-replayed"), "true")
        self.assertEqual(again["id"], created["id"])
        _, _, profiles = self._request("GET", "/api/v1/profiles")
        self.assertEqual(len(profiles["profiles"]), 3)

        comfort_headers = {"Idempotency-Key": "comfort-1"}
        status, _, comfort = self._request(
            "PUT", f"/api/v1/profiles/{created['id']}/comfort", {"motion": "still"}, comfort_headers
        )
        self.assertEqual(status, 200)
        status, replay_headers, replay = self._request(
            "PUT", f"/api/v1/profiles/{created['id']}/comfort", {"motion": "still"}, comfort_headers
        )
        self.assertEqual(replay_headers.get("idempotency-replayed"), "true")
        self.assertEqual(replay, comfort)

    def test_sync_replay_preserves_etag_and_304(self) -> None:
        headers = {"Idempotency-Key": "sync-1"}
        body = {"device_id": "ios-1", "platform": "ios", "client_revision": 1}
        status, first_headers, first = self._request("POST", "/api/v1/profiles/1/sync", body, headers)
        self.assertEqual(status, 200)
        status, replay_headers, replay = self._request("POST", "/api/v1/profiles/1/sync", body, headers)
        self.assertEqual(status, 200)
        self.assertEqual(replay_headers.get("idempotency-replayed"), "true")
        self.assertEqual(replay_headers.get("etag"), first_headers.get("etag"))
        self.assertEqual(replay, first)

        conditional = {"Idempotency-Key": "sync-2", "If-None-Match": first_headers["etag"]}
        status, _, empty = self._request("POST", "/api/v1/profiles/1/sync", body, conditional)
        self.assertEqual(status, 304)
        self.assertIsNone(empty)
        status, replay_headers, empty = self._request("POST", "/api/v1/profiles/1/sync", body, conditional)
        self.assertEqual(status, 304)
        self.assertIsNone(empty)
        self.assertEqual(replay_headers.get("idempotency-replayed"), "true")
        self.assertEqual(replay_headers.get("etag"), first_headers.get("etag"))

    def test_expired_key_allows_write_again(self) -> None:
        clock = FakeClock()
        self.repo.idempotency._clock = clock
        payload = {"session_day": "2026-12-27", "calm_ms_delta": 1000}
        headers = {"Idempotency-Key": "ttl-1"}
        self._request("POST", "/api/v1/profiles/1/sessions", payload, headers)
        clock.advance(self.repo.idempotency.ttl_seconds + 1)
        status, replay_headers, _ = self._request("POST", "/api/v1/profiles/1/sessions", payload, headers)
        self.assertEqual(status, 200)
        self.assertNotIn("idempotency-replayed", replay_headers)
        self.assertEqual(self._calm_ms("2026-12-27"), 2000)
        self.assertEqual(self.repo.idempotency.count(), 1)

    def test_concurrent_retries_apply_write_once(self) -> None:
        payload = {"session_day": "2026-12-27", "calm_ms_delta": 5000}
        headers = {"Idempotency-Key": "concurrent-1"}
        results: list[int] = []
        lock = threading.Lock()

        def worker() -> None:
            status, _, _ = self._request("POST", "/api/v1/profiles/1/sessions", payload, headers)
            with lock:
                results.append(status)

        threads = [threading.Thread(target=worker) for _ in range(6)]
        for t in threads:
            t.start()
        for t in threads:
            t.join(timeout=10)
        self.assertEqual(len(results), 6)
        self.assertTrue(set(results) <= {200, 409}, results)
        self.assertIn(200, results)
        self.assertEqual(self._calm_ms("2026-12-27"), 5000)

    def test_cors_preflight_allows_idempotency_header(self) -> None:
        status, headers, _ = self._request("OPTIONS", "/api/v1/profiles/1/sessions")
        self.assertEqual(status, 204)
        self.assertIn("Idempotency-Key", headers["access-control-allow-headers"])


if __name__ == "__main__":
    unittest.main()
