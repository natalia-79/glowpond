"""Idempotency-Key handling for mutating Sanctuary API requests."""

from __future__ import annotations

import hashlib
import json
import re
import sqlite3
import threading
import time
import uuid
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any, Callable

from .models import SanctuaryError

DEFAULT_TTL_SECONDS = 24 * 60 * 60
DEFAULT_LEASE_SECONDS = 120
MAX_KEY_LENGTH = 255

# Visible ASCII without spaces, matching the usual Idempotency-Key conventions.
KEY_RE = re.compile(r"^[\x21-\x7E]{1,255}$")

REPLAYED_HEADER = "Idempotency-Replayed"


class IdempotencyKeyError(SanctuaryError):
    """The Idempotency-Key header is malformed."""

    status_code = 400


class IdempotencyConflictError(SanctuaryError):
    """A request with the same key is still being processed."""

    status_code = 409


class IdempotencyMismatchError(SanctuaryError):
    """The key was already used for a different request."""

    status_code = 422


@dataclass
class StoredResponse:
    status: int
    body: str
    headers: dict[str, str] = field(default_factory=dict)


@dataclass
class Reservation:
    key: str
    reservation_id: str


def validate_key(raw: str) -> str:
    key = raw.strip()
    if not key:
        raise IdempotencyKeyError("Idempotency-Key cannot be empty")
    if len(key) > MAX_KEY_LENGTH or not KEY_RE.match(key):
        raise IdempotencyKeyError(
            f"Idempotency-Key must be 1 to {MAX_KEY_LENGTH} visible ASCII characters without spaces"
        )
    return key


def request_fingerprint(
    method: str,
    path: str,
    body: dict[str, Any],
    *,
    if_none_match: str | None = None,
) -> str:
    """SHA-256 of the canonical method, path, JSON body, and conditional header."""
    document = {
        "method": method.upper(),
        "path": path,
        "body": body,
        "if_none_match": (if_none_match or "").strip(),
    }
    canonical = json.dumps(document, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


class IdempotencyStore:
    """SQLite-backed record of keyed writes and their stored responses."""

    def __init__(
        self,
        conn: sqlite3.Connection,
        lock: threading.RLock,
        *,
        ttl_seconds: int = DEFAULT_TTL_SECONDS,
        lease_seconds: int = DEFAULT_LEASE_SECONDS,
        clock: Callable[[], float] = time.time,
    ) -> None:
        if ttl_seconds <= 0:
            raise ValueError("ttl_seconds must be positive")
        self._conn = conn
        self._lock = lock
        self.ttl_seconds = int(ttl_seconds)
        self.lease_seconds = int(lease_seconds)
        self._clock = clock

    def purge_expired(self) -> int:
        """Delete keys whose TTL has elapsed. Returns the number removed."""
        now = int(self._clock())
        with self._lock:
            cur = self._conn.execute("DELETE FROM idempotency_keys WHERE expires_at <= ?", (now,))
            self._conn.commit()
            return int(cur.rowcount or 0)

    def begin(self, key: str, fingerprint: str) -> Reservation | StoredResponse:
        """Reserve a key for a new request, or return the stored response to replay.

        Raises IdempotencyConflictError when the same key is still in flight and
        IdempotencyMismatchError when a completed key is reused with a different
        request.
        """
        now = int(self._clock())
        with self._lock:
            self._conn.execute("DELETE FROM idempotency_keys WHERE expires_at <= ?", (now,))
            row = self._conn.execute(
                "SELECT * FROM idempotency_keys WHERE idempotency_key = ?",
                (key,),
            ).fetchone()

            if row is not None:
                same_request = row["request_fingerprint"] == fingerprint
                if row["state"] == "completed":
                    if not same_request:
                        self._conn.commit()
                        raise IdempotencyMismatchError(
                            "Idempotency-Key was already used with a different request"
                        )
                    self._conn.commit()
                    return StoredResponse(
                        status=int(row["response_status"]),
                        body=row["response_body"] or "",
                        headers=json.loads(row["response_headers"] or "{}"),
                    )

                lease_active = now - int(row["reserved_at"]) < self.lease_seconds
                if lease_active:
                    self._conn.commit()
                    if not same_request:
                        raise IdempotencyConflictError(
                            "Idempotency-Key is in use by a different request that is still processing"
                        )
                    raise IdempotencyConflictError(
                        "A request with this Idempotency-Key is still being processed"
                    )
                # The earlier attempt was abandoned (for example the process
                # stopped mid-request); let this attempt take the key over.
                self._conn.execute("DELETE FROM idempotency_keys WHERE idempotency_key = ?", (key,))

            reservation_id = uuid.uuid4().hex
            created_at = datetime.fromtimestamp(now, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
            self._conn.execute(
                """
                INSERT INTO idempotency_keys (
                    idempotency_key, request_fingerprint, reservation_id, state,
                    response_headers, created_at, reserved_at, expires_at
                ) VALUES (?, ?, ?, 'in_progress', '{}', ?, ?, ?)
                """,
                (key, fingerprint, reservation_id, created_at, now, now + self.ttl_seconds),
            )
            self._conn.commit()
            return Reservation(key=key, reservation_id=reservation_id)

    def complete(
        self,
        reservation: Reservation,
        status: int,
        body: str,
        headers: dict[str, str] | None = None,
    ) -> None:
        with self._lock:
            self._conn.execute(
                """
                UPDATE idempotency_keys
                SET state = 'completed',
                    response_status = ?,
                    response_body = ?,
                    response_headers = ?
                WHERE idempotency_key = ? AND reservation_id = ?
                """,
                (
                    int(status),
                    body,
                    json.dumps(headers or {}, sort_keys=True, separators=(",", ":")),
                    reservation.key,
                    reservation.reservation_id,
                ),
            )
            self._conn.commit()

    def abort(self, reservation: Reservation) -> None:
        """Release a reservation whose request failed without a storable response."""
        with self._lock:
            self._conn.execute(
                """
                DELETE FROM idempotency_keys
                WHERE idempotency_key = ? AND reservation_id = ? AND state = 'in_progress'
                """,
                (reservation.key, reservation.reservation_id),
            )
            self._conn.commit()

    def count(self) -> int:
        with self._lock:
            return int(self._conn.execute("SELECT COUNT(*) FROM idempotency_keys").fetchone()[0])
