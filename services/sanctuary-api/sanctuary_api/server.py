"""HTTP server for GlowPond Sanctuary Sync & Reflection API."""

from __future__ import annotations

import json
import re
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import parse_qs, urlparse

from .idempotency import (
    REPLAYED_HEADER,
    Reservation,
    StoredResponse,
    request_fingerprint,
    validate_key,
)
from .models import NotFoundError, SanctuaryError, ValidationError
from .repository import SanctuaryRepository

MAX_BODY_BYTES = 64 * 1024

PROFILE_RE = re.compile(r"^/api/v1/profiles/(\d+)$")
COMFORT_RE = re.compile(r"^/api/v1/profiles/(\d+)/comfort$")
SESSIONS_RE = re.compile(r"^/api/v1/profiles/(\d+)/sessions$")
REFLECTIONS_RE = re.compile(r"^/api/v1/profiles/(\d+)/reflections$")
SYNC_RE = re.compile(r"^/api/v1/profiles/(\d+)/sync$")
EXPORT_RE = re.compile(r"^/api/v1/profiles/(\d+)/export$")


class SanctuaryHTTPServer(ThreadingHTTPServer):
    allow_reuse_address = True

    def __init__(
        self,
        server_address: tuple[str, int],
        repository: SanctuaryRepository,
        cors_origin: str = "*",
    ) -> None:
        self.repository = repository
        self.cors_origin = cors_origin
        super().__init__(server_address, SanctuaryRequestHandler)


class SanctuaryRequestHandler(BaseHTTPRequestHandler):
    server: SanctuaryHTTPServer

    def log_message(self, format: str, *args: Any) -> None:  # noqa: A003
        return

    def _send_common_headers(self, extra: dict[str, str] | None = None) -> None:
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Access-Control-Allow-Origin", self.server.cors_origin)
        self.send_header("Access-Control-Allow-Methods", "GET, POST, PUT, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type, If-None-Match, Idempotency-Key")
        self.send_header("Access-Control-Expose-Headers", "ETag, Idempotency-Replayed")
        if extra:
            for key, value in extra.items():
                self.send_header(key, value)

    def _send_json(
        self,
        status: int,
        payload: Any,
        extra_headers: dict[str, str] | None = None,
    ) -> None:
        body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self._send_common_headers(extra_headers)
        self.end_headers()
        self.wfile.write(body)

    def _send_empty(self, status: int, extra_headers: dict[str, str] | None = None) -> None:
        self.send_response(status)
        self.send_header("Content-Length", "0")
        self._send_common_headers(extra_headers)
        self.end_headers()

    def _send_stored(self, stored: StoredResponse) -> None:
        headers = dict(stored.headers)
        headers[REPLAYED_HEADER] = "true"
        if stored.body == "":
            self._send_empty(stored.status, headers)
            return
        body = stored.body.encode("utf-8")
        self.send_response(stored.status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self._send_common_headers(headers)
        self.end_headers()
        self.wfile.write(body)

    def _mutation(
        self,
        method: str,
        path: str,
        perform: Any,
    ) -> None:
        """Run a mutating handler, honoring an optional Idempotency-Key header.

        ``perform(body)`` returns ``(status, payload, headers, empty)``. With a
        key, the first attempt reserves the key and stores its response;
        identical retries replay the stored response, a retry that overlaps the
        original gets 409, and reuse of the key for a different request gets 422.
        """
        body = self._read_json_body()
        raw_key = self.headers.get("Idempotency-Key")
        if raw_key is None:
            status, payload, headers, empty = perform(body)
            if empty:
                self._send_empty(status, headers)
            else:
                self._send_json(status, payload, headers)
            return

        key = validate_key(raw_key)
        fingerprint = request_fingerprint(
            method, path, body, if_none_match=self.headers.get("If-None-Match")
        )
        store = self.server.repository.idempotency
        outcome = store.begin(key, fingerprint)
        if isinstance(outcome, StoredResponse):
            self._send_stored(outcome)
            return

        reservation: Reservation = outcome
        try:
            status, payload, headers, empty = perform(body)
        except SanctuaryError as err:
            if err.status_code >= 500:
                store.abort(reservation)
                raise
            # Client errors are deterministic for the same request, so store
            # them and replay them on retry.
            error_payload = {"error": str(err)}
            store.complete(
                reservation,
                int(err.status_code),
                json.dumps(error_payload, separators=(",", ":")),
                {},
            )
            self._send_json(err.status_code, error_payload)
            return
        except Exception:
            store.abort(reservation)
            raise

        stored_body = "" if empty else json.dumps(payload, separators=(",", ":"))
        store.complete(reservation, int(status), stored_body, dict(headers or {}))
        if empty:
            self._send_empty(status, headers)
        else:
            self._send_json(status, payload, headers)

    def _read_json_body(self) -> dict[str, Any]:
        length_header = self.headers.get("Content-Length", "0")
        try:
            length = int(length_header)
        except ValueError as exc:
            raise ValidationError("Invalid Content-Length header") from exc
        if length < 0 or length > MAX_BODY_BYTES:
            raise SanctuaryError("Request payload too large", HTTPStatus.REQUEST_ENTITY_TOO_LARGE)
        if length == 0:
            return {}
        content_type = self.headers.get("Content-Type", "")
        if content_type and "application/json" not in content_type.lower():
            raise SanctuaryError(
                "Content-Type must be application/json",
                HTTPStatus.UNSUPPORTED_MEDIA_TYPE,
            )
        raw = self.rfile.read(length)
        try:
            parsed = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise ValidationError("Request body must be valid JSON") from exc
        if not isinstance(parsed, dict):
            raise ValidationError("JSON body must be an object")
        return parsed

    def _parse_int_query(self, qs: dict[str, list[str]], key: str, default: int) -> int:
        if key not in qs:
            return default
        try:
            return int(qs[key][0])
        except (ValueError, IndexError) as exc:
            raise ValidationError(f"Query parameter '{key}' must be an integer") from exc

    def _handle(self, method: str) -> None:
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/") or "/"
        qs = parse_qs(parsed.query)
        repo = self.server.repository

        try:
            if method == "OPTIONS":
                self._send_empty(HTTPStatus.NO_CONTENT)
                return

            if method == "GET" and path == "/healthz":
                self._send_json(HTTPStatus.OK, {"status": "ok", "service": "glowpond-sanctuary-api"})
                return

            if method == "GET" and path == "/readyz":
                ready = repo.ping()
                status = HTTPStatus.OK if ready else HTTPStatus.SERVICE_UNAVAILABLE
                self._send_json(status, {"status": "ready" if ready else "unavailable"})
                return

            if method == "GET" and path == "/api/v1/sound-presets":
                profile_id = (
                    self._parse_int_query(qs, "profile_id", 0) if "profile_id" in qs else None
                )
                presets = repo.list_sound_presets(profile_id=profile_id)
                self._send_json(HTTPStatus.OK, {"presets": presets})
                return

            if path == "/api/v1/profiles":
                if method == "GET":
                    self._send_json(HTTPStatus.OK, {"profiles": repo.list_profiles()})
                    return
                if method == "POST":
                    self._mutation(
                        method,
                        path,
                        lambda body: (HTTPStatus.CREATED, repo.create_profile(body), None, False),
                    )
                    return

            if m := PROFILE_RE.match(path):
                if method == "GET":
                    self._send_json(HTTPStatus.OK, repo.get_profile(int(m.group(1))))
                    return

            if m := COMFORT_RE.match(path):
                if method == "PUT":
                    profile_id = int(m.group(1))
                    self._mutation(
                        method,
                        path,
                        lambda body: (
                            HTTPStatus.OK,
                            repo.update_comfort(profile_id, body),
                            None,
                            False,
                        ),
                    )
                    return

            if m := SESSIONS_RE.match(path):
                profile_id = int(m.group(1))
                if method == "GET":
                    limit = self._parse_int_query(qs, "limit", 30)
                    self._send_json(
                        HTTPStatus.OK,
                        {"sessions": repo.list_sessions(profile_id, limit=limit)},
                    )
                    return
                if method == "POST":
                    self._mutation(
                        method,
                        path,
                        lambda body: (
                            HTTPStatus.OK,
                            repo.record_calm_session(profile_id, body),
                            None,
                            False,
                        ),
                    )
                    return

            if m := REFLECTIONS_RE.match(path):
                profile_id = int(m.group(1))
                if method == "GET":
                    limit = self._parse_int_query(qs, "limit", 20)
                    self._send_json(
                        HTTPStatus.OK,
                        {"reflections": repo.list_reflections(profile_id, limit=limit)},
                    )
                    return
                if method == "POST":
                    self._mutation(
                        method,
                        path,
                        lambda body: (
                            HTTPStatus.CREATED,
                            repo.add_reflection(profile_id, body),
                            None,
                            False,
                        ),
                    )
                    return

            if m := SYNC_RE.match(path):
                if method == "POST":
                    profile_id = int(m.group(1))

                    def perform_sync(body: dict[str, Any]) -> tuple[int, Any, dict[str, str], bool]:
                        etag = self.headers.get("If-None-Match") or body.get("known_state_hash")
                        result, unchanged = repo.sync_snapshot(profile_id, body, if_none_match=etag)
                        headers = {"ETag": f'"{result["state_hash"]}"'}
                        if unchanged and self.headers.get("If-None-Match"):
                            return HTTPStatus.NOT_MODIFIED, None, headers, True
                        return HTTPStatus.OK, result, headers, False

                    self._mutation(method, path, perform_sync)
                    return

            if m := EXPORT_RE.match(path):
                if method == "GET":
                    profile_id = int(m.group(1))
                    export_doc = repo.export_profile_json(profile_id)
                    self._send_json(
                        HTTPStatus.OK,
                        export_doc,
                        {"Content-Disposition": f'attachment; filename="glowpond-profile-{profile_id}.json"'},
                    )
                    return

            raise NotFoundError(f"Route not found: {method} {path}")
        except SanctuaryError as err:
            self._send_json(err.status_code, {"error": str(err)})
        except Exception:  # pragma: no cover
            self._send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": "Internal sanctuary error"})

    def do_OPTIONS(self) -> None:
        self._handle("OPTIONS")

    def do_GET(self) -> None:
        self._handle("GET")

    def do_POST(self) -> None:
        self._handle("POST")

    def do_PUT(self) -> None:
        self._handle("PUT")
