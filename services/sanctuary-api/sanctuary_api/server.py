"""HTTP server for GlowPond Sanctuary Sync & Reflection API."""

from __future__ import annotations

import json
import re
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import parse_qs, urlparse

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
        self.send_header("Access-Control-Allow-Headers", "Content-Type, If-None-Match")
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
                    created = repo.create_profile(self._read_json_body())
                    self._send_json(HTTPStatus.CREATED, created)
                    return

            if m := PROFILE_RE.match(path):
                if method == "GET":
                    self._send_json(HTTPStatus.OK, repo.get_profile(int(m.group(1))))
                    return

            if m := COMFORT_RE.match(path):
                if method == "PUT":
                    updated = repo.update_comfort(int(m.group(1)), self._read_json_body())
                    self._send_json(HTTPStatus.OK, updated)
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
                    session = repo.record_calm_session(profile_id, self._read_json_body())
                    self._send_json(HTTPStatus.OK, session)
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
                    note = repo.add_reflection(profile_id, self._read_json_body())
                    self._send_json(HTTPStatus.CREATED, note)
                    return

            if m := SYNC_RE.match(path):
                if method == "POST":
                    profile_id = int(m.group(1))
                    body = self._read_json_body()
                    etag = self.headers.get("If-None-Match") or body.get("known_state_hash")
                    result, unchanged = repo.sync_snapshot(profile_id, body, if_none_match=etag)
                    headers = {"ETag": f'"{result["state_hash"]}"'}
                    if unchanged and self.headers.get("If-None-Match"):
                        self._send_empty(HTTPStatus.NOT_MODIFIED, headers)
                        return
                    self._send_json(HTTPStatus.OK, result, headers)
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
