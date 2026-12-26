# GlowPond Ritual Stream & Breath Cadence Service

Zero-dependency Go 1.22 service that serves calm breath presets, tracks breath sessions, publishes a sanctuary pulse, streams breath phases over Server-Sent Events, and evaluates daily ritual reminders against quiet hours.

The service keeps sessions in memory and uses only the Go standard library. Default breath presets match `db/migrations/003_ritual_schedules.sql`: `lotus-4-4-6`, `box-4-4-4-4`, `evening-4-7-8`, and `soft-ripple-5-5`.

## Endpoints

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/healthz` | Liveness probe |
| `GET` | `/api/v1/presets` | List built-in breath presets and cycle durations |
| `GET` | `/api/v1/pulse` | Aggregate active sessions, completed sessions, and mindful minutes |
| `GET` | `/api/v1/sessions` | List breath sessions, newest first |
| `POST` | `/api/v1/sessions` | Start a breath session (`{"preset":"lotus-4-4-6","cycles":4}`) |
| `GET` | `/api/v1/sessions/{id}` | Fetch one breath session |
| `POST` | `/api/v1/sessions/{id}/complete` | Mark a breath session completed |
| `GET` | `/api/v1/sessions/{id}/stream` | SSE stream of `phase` events and a final `complete` event |
| `POST` | `/api/v1/schedules/evaluate` | Evaluate whether a ritual reminder should fire |

The stream accepts `?max_events=N` to stop after N `phase` events, which keeps clients and tests from waiting for the full cadence. Closing the request also ends the stream.

Schedule evaluation accepts `at` (RFC3339), `timezone` (IANA name), `quiet_hours_start`, `quiet_hours_end`, `ritual_time`, and `enabled`. Quiet hours may cross midnight, such as `22:00`-`07:00`. The start is inclusive and the end is exclusive. The response includes `should_notify`, `in_quiet_hours`, and `next_window_utc`. A ritual time that falls inside quiet hours is deferred until quiet hours end.

## Environment variables

- `PORT` (default `8091`)
- `TICK_INTERVAL_MS` (default `1000`) — interval between SSE phase events
- `CORS_ORIGIN` (default `*`)

## Running & testing locally

```bash
# Run unit and HTTP integration tests
cd services/ritual-stream
go test -race -v ./...

# Start the service on port 8091
go run ./cmd/ritual-stream
```

Build the container from the repository root:

```bash
docker build -f services/ritual-stream/Dockerfile -t glowpond-ritual-stream .
```
