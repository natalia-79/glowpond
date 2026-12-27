# GlowPond Sanctuary Sync & Reflection API

Lightweight Python 3 + SQLite service that backs GlowPond's cross-device sanctuary sync, lotus session tracking, gentle reflection notes, and portable JSON exports.

Uses only the Python standard library (`sqlite3`, `http.server`, `hashlib`, `json`) and directly applies `db/schema.sql` and every file in `db/migrations/` in order.

## Endpoints

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/healthz` | Liveness probe |
| `GET` | `/readyz` | Readiness probe (verifies SQLite connection) |
| `GET` | `/api/v1/profiles` | List sanctuary profiles with weekly calm summaries |
| `POST` | `/api/v1/profiles` | Create a new sanctuary profile and default comfort preferences |
| `GET` | `/api/v1/profiles/{id}` | Fetch profile, comfort settings, active intentions, and latest lotus stage |
| `PUT` | `/api/v1/profiles/{id}/comfort` | Update motion, theme, text density, and reduced-motion override |
| `GET` | `/api/v1/profiles/{id}/sessions` | List recent lotus sessions with computed bloom stage |
| `POST` | `/api/v1/profiles/{id}/sessions` | Record or accumulate calm time for a day (updates `days_visited` on new days) |
| `GET` | `/api/v1/profiles/{id}/reflections` | List gentle post-session reflection notes |
| `POST` | `/api/v1/profiles/{id}/reflections` | Save a mood-tagged reflection note (up to 280 characters) |
| `POST` | `/api/v1/profiles/{id}/sync` | Sync snapshot for `web`, `ios`, `macos`, or `android` with SHA-256 ETag / `304 Not Modified` |
| `GET` | `/api/v1/profiles/{id}/export` | Download full portable sanctuary JSON backup |
| `GET` | `/api/v1/sound-presets` | List global and profile-specific ambient sound presets |

## Idempotent writes

Every mutating endpoint (`POST /api/v1/profiles`, `PUT /api/v1/profiles/{id}/comfort`, `POST /api/v1/profiles/{id}/sessions`, `POST /api/v1/profiles/{id}/reflections`, and `POST /api/v1/profiles/{id}/sync`) accepts an optional `Idempotency-Key` header. Clients that retry writes, such as the offline queues in the mobile companions, should generate one key per logical write and send the same key on every attempt.

- The key must be 1 to 255 visible ASCII characters without spaces; anything else returns `400`.
- The first request with a key is applied normally and its status, body, and `ETag` are stored in the `idempotency_keys` table (`db/migrations/005_idempotency_keys.sql`).
- A retry with the same key and the same request (method, path, JSON body regardless of key order, and `If-None-Match`) replays the stored response, including `304 Not Modified` sync responses, and adds `Idempotency-Replayed: true`. Calm-time deltas and reflection notes are therefore applied only once.
- Reusing a completed key for a different request returns `422 Unprocessable Content`.
- A retry that arrives while the original request is still being processed returns `409 Conflict`; retry later with the same key.
- Client errors such as `400` or `404` are stored and replayed too. Unexpected server errors release the key so the client can retry.
- Keys expire after 24 hours by default and expired rows are removed on startup and on each keyed request. An attempt abandoned mid-request (for example by a process restart) releases its key after a two-minute lease.
- CORS preflight responses allow the `Idempotency-Key` request header and expose `ETag` and `Idempotency-Replayed`.

## Environment variables

- `GLOWPOND_HOST` (default `0.0.0.0`)
- `GLOWPOND_PORT` (default `8090`)
- `GLOWPOND_DB_PATH` (default `/data/glowpond.db`)
- `GLOWPOND_SEED` (default `true` — seeds sample records only when `sanctuary_profiles` is empty)
- `GLOWPOND_CORS_ORIGIN` (default `*`)
- `GLOWPOND_IDEMPOTENCY_TTL_SECONDS` (default `86400` — how long stored idempotent responses are kept)

## Running & testing locally

```bash
# Run unit and HTTP integration tests
PYTHONPATH=services/sanctuary-api python3 -m unittest discover -s services/sanctuary-api/tests -v

# Start local API server with an ephemeral SQLite file
GLOWPOND_DB_PATH=/tmp/glowpond.db PYTHONPATH=services/sanctuary-api python3 -m sanctuary_api
```
