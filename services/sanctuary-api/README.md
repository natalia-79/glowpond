# GlowPond Sanctuary Sync & Reflection API

Lightweight Python 3 + SQLite service that backs GlowPond's cross-device sanctuary sync, lotus session tracking, gentle reflection notes, and portable JSON exports.

Uses only the Python standard library (`sqlite3`, `http.server`, `hashlib`, `json`) and directly applies `db/schema.sql` and `db/migrations/002_sync_journal.sql`.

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

## Environment variables

- `GLOWPOND_HOST` (default `0.0.0.0`)
- `GLOWPOND_PORT` (default `8090`)
- `GLOWPOND_DB_PATH` (default `/data/glowpond.db`)
- `GLOWPOND_SEED` (default `true` — seeds sample records only when `sanctuary_profiles` is empty)
- `GLOWPOND_CORS_ORIGIN` (default `*`)

## Running & testing locally

```bash
# Run unit and HTTP integration tests
PYTHONPATH=services/sanctuary-api python3 -m unittest discover -s services/sanctuary-api/tests -v

# Start local API server with an ephemeral SQLite file
GLOWPOND_DB_PATH=/tmp/glowpond.db PYTHONPATH=services/sanctuary-api python3 -m sanctuary_api
```
