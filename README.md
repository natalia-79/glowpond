# GlowPond

A calm lotus pond and a quiet, safe space to rest. GlowPond is designed to be gentle on the senses and easy to understand: a soft, low-glare background, plain labels, predictable controls, and no pressure to keep up.

**Live:** https://natalia-79.github.io/glowpond/

## A calm place to be

- **Tranquil pond:** muted sage and slate-teal mist water, soft diffuse light, gentle lily pads, and a few slow-drifting lights. The centre of the pond stays open so your personal lotus is a restful focal point.
- **Plain, warm labels:** every button says what it does: **My Lotus**, **Breathe**, **Sounds**, **Comfort** and **Scene**. A short line under the buttons explains the choices.
- **One panel at a time:** opening a panel closes any other panel and softly dims the pond, so attention stays in one place. Press **Escape**, the close button, or tap outside to return to the pond.
- **Sounds start off:** there is never surprise audio. When you turn sounds on, they fade in gently, and **Quiet All** silences everything in one tap.

## Comfort settings

Open **Comfort** in the main bar to make the pond feel right for you. Your choices are remembered on your next visit.

- **Motion**
  - **Still:** no movement in the water, lights or petals.
  - **Gentle:** very slow, soothing movement (the default).
  - **Flowing:** a little livelier.
  - If your device asks for reduced motion, GlowPond starts in **Still**.
- **Colours**
  - **Soft Mist:** calm, low-glare dark sage (the default).
  - **Warm Paper:** soft, low-glare warm cream and muted sage for a light look.
  - **Clear Contrast:** a stronger-contrast palette with clearly readable text.
- **Text**
  - **Standard:** the default size.
  - **Extra Spacious:** larger text, more space between lines, slightly wider letter spacing and a clear sans-serif typeface.
- **Screen:** switch to full screen if you like.

## My Lotus

A gentle daily goal for your lotus, in three small steps:

1. **Pick or write a gentle intention**, such as "Unwind after work" or "Read peacefully".
2. **Choose an easy daily pace:** 2, 5, 10, 15 or 20 minutes.
3. **Tend your lotus whenever you're ready.** Use **Tend Lotus** to add a calm minute, or **Mark today complete**.

Your lotus sits in the centre of the pond inside a soft progress ring and opens through six stages: Resting Bud, Awakening, Unfurling, Blooming, Full Bloom and Radiant. Progress is counted as **Days visited**, never as a streak to protect. No rush: your lotus waits warmly, even if you take a break.

## Breathe

One tap on **Breathe** starts a calm rhythm: breathe in for 4 seconds, hold gently for 2, and breathe out slowly for 6. Words, a countdown and a progress bar guide you, so it works even when motion is set to **Still**. You can choose a **Slower pace** (6 · 3 · 9 seconds), **Pause**, or **Stop** at any time.

## Sounds

Open **Sounds** to turn on a warm pad, soft rain and occasional wind chimes, and to set each volume. Sounds always begin off.

## Scenes

**Scene** cycles through four painted moods: Soft Mist, Warm Dawn, Quiet Dusk and Moonlit Stillness. Every scene is drawn on the page, so nothing needs to load from elsewhere.

## Accessibility

- Touch targets are at least 48 pixels, with comfortable spacing.
- Clear focus outlines for keyboard use, and **Escape** closes the open panel.
- Buttons and panels describe their state to screen readers, and status changes are announced politely.
- Works on phones and desktops without sideways scrolling.

## Quick start

```bash
cd glowpond
npx serve web
```

Open the local URL, tap the water for soft ripples, and explore **My Lotus**, **Breathe**, **Sounds** and **Comfort**.

## Optional web sync

GlowPond saves everything in your browser by default. To keep an extra copy, open **Comfort**, expand **Sync to a server**, and enter the address of your Sanctuary Sync API. You can create a new profile or connect to an existing profile number. Nothing is sent until you turn sync on.

The browser copies today's calm time, intentions, scenes and comfort settings to that server. It is a one-way copy: changes made on other devices are not downloaded into the browser. Calm time is sent about once a minute. Waiting changes survive reloads and are sent when the connection returns, with a stable `Idempotency-Key` so retries do not add the same calm time twice. **My Lotus** shows a quiet sync status while sync is on. Resetting today's progress affects only the browser; the server keeps its recorded history.

Run the browser sync tests and the live API contract test with Node.js 20 or later and Python 3:

```bash
npm test
```

## Project layout

```
web/
  index.html        page structure, panels and comfort settings
  css/style.css     calm themes, text comfort and layout
  js/sync.js        optional server sync and persistent offline queue
  js/pond.js        pond drawing, lotus goals, breathing, sounds and scenes
  favicon.svg       lotus icon
  icons/            app icons
  manifest.json     web app manifest
```

## App store path (iOS + Android)

GlowPond is a static web app prepared for Capacitor.

```bash
npm install
npx cap init GlowPond com.glowpond.app --web-dir web
npx cap add ios
npx cap add android
npx cap sync
```

## Mobile companion packages

Shared sanctuary state models, daily rollover logic, Comfort settings, guided breathing timings (4 · 2 · 6 and 6 · 3 · 9), and quiet-by-default audio rules are also packaged for native mobile companions:

- **iOS / macOS (Swift):** `mobile/ios/` — Swift Package (`GlowPondCore` library, `GlowPondApp` SwiftUI companion view with reduced-motion and VoiceOver support, and XCTest suite). Run `swift test` inside `mobile/ios`.
- **Android (Kotlin):** `mobile/android/` — Kotlin JVM 17 Gradle module (`com.glowpond.core` state holder and service clients, `com.glowpond.ui` declarative screen and palette tokens, and JUnit 5 tests). Run `gradle test` inside `mobile/android`.

### Swift sync, breath cadence, and ritual scheduling

`GlowPondCore` also includes a service layer that talks to the Sanctuary Sync API and Ritual Stream service:

- **Sanctuary sync client** (`SanctuarySyncClient`): `Codable` models for profiles, lotus sessions, reflections, comfort preferences, and `glowpond.sanctuary.v1` exports, plus calls for recording calm time, saving reflections, updating comfort, exporting, and `POST /sync` with `If-None-Match` / `304 Not Modified` handling.
- **Ritual Stream client** (`RitualStreamClient`): breath presets, session start/complete, bounded SSE collection (`?max_events=N`) decoded by an incremental `SSEParser`, and remote schedule evaluation.
- **Offline queue** (`OfflineSyncQueue`): ordered, persistable queue of writes made offline. It replays in capture order, stops on connectivity failures, drops rejected writes, coalesces pending comfort updates, and checks whether an uncertain calm-time or reflection delivery already landed before retrying, so calm minutes are not double counted. Each queued write gets a stable idempotency key when it is enqueued, and every delivery attempt sends that key in the `Idempotency-Key` header so the Sanctuary API replays the original response instead of applying a retried write twice. A `409` from an attempt that is still being processed is retried later with the same key. The sync client methods accept an optional idempotency key for direct calls as well.
- **Conflict resolution** (`SanctuaryReconciler`): merges local lotus state with a server snapshot. Calm time for the day takes the larger value plus queued offline minutes, days visited never decreases, queued intention edits win over the server copy, and comfort follows the server unless a local comfort update is still queued.
- **Breath cadence engine** (`BreathCadenceEngine`, `BreathSessionClock`): reproduces ritual-stream phase timing for the built-in presets (Lotus Breath, Box Breath, Evening Unwind, Soft Ripple), including rest phases and skipped zero-length holds, with a pausable session clock and lotus openness curve.
- **Ritual schedule evaluator** (`RitualScheduleEvaluator`): offline equivalent of `POST /api/v1/schedules/evaluate`, with overnight quiet hours, deferred ritual times, and IANA time zones.
- **Sync status coordinator** (`SyncStatusCoordinator`, `SyncStatusReducer`): a small state machine that tracks whether sanctuary sync is idle, syncing, waiting offline with queued writes, paused on a conflict, or retrying after an error. It drives the offline queue, records the last successful sync time, and schedules exponential backoff (2s doubling up to 2 minutes) before automatic retries; a manual retry can run sooner, but nothing syncs while offline or while a conflict is unresolved. Writes rejected by the server move the status to conflict until it is resolved. `SyncStatusPresentation` turns the status into short, gentle text such as "Up to date", "3 changes waiting to sync", or "Next try in 5s", and the SwiftUI `SyncStatusView` in `GlowPondApp` shows it as a quiet capsule with an optional **Try now** button.

HTTP access goes through the `HTTPTransport` protocol, so the clients can be tested with stubbed responses. The live contract tests run only when `GLOWPOND_LIVE_SANCTUARY_URL` and `GLOWPOND_LIVE_RITUAL_URL` point at running services:

```bash
cd mobile/ios
swift test

# Optional: verify against locally running services
GLOWPOND_LIVE_SANCTUARY_URL=http://127.0.0.1:8090 \
GLOWPOND_LIVE_RITUAL_URL=http://127.0.0.1:8091 \
swift test --filter LiveServiceContractTests
```

### Kotlin sync, breath cadence, and ritual scheduling

The Android companion in `mobile/android/` includes the same service layer as `GlowPondCore`, written in Kotlin for JVM 17 and using Gson for JSON and `java.net.http` for HTTP:

- **Sanctuary sync client** (`SanctuarySyncClient`): models for profiles, lotus sessions, reflections, comfort preferences, and `glowpond.sanctuary.v1` exports, plus calls for recording calm time, saving reflections, updating comfort, exporting, and `POST /sync` with `If-None-Match` / `304 Not Modified` handling. Sync requests default to the `android` platform.
- **Ritual Stream client** (`RitualStreamClient`): breath presets, session start/complete, bounded SSE collection (`?max_events=N`) decoded by an incremental `SSEParser` that handles chunk boundaries and CRLF line endings, and remote schedule evaluation.
- **Offline queue** (`OfflineSyncQueue`): ordered queue of writes made offline that can be saved and restored as JSON. It replays in capture order, stops on connectivity failures, drops rejected writes, coalesces pending comfort updates, and checks whether an uncertain calm-time or reflection delivery already landed before retrying, so calm minutes are not double counted. Each queued write gets a stable idempotency key when it is enqueued, and every delivery attempt sends that key in the `Idempotency-Key` header so the Sanctuary API replays the original response instead of applying a retried write twice. A `409` from an attempt that is still being processed is retried later with the same key. The sync client methods accept an optional idempotency key for direct calls as well.
- **Conflict resolution** (`SanctuaryReconciler`): merges local lotus state with a server snapshot. Calm time for the day takes the larger value plus queued offline minutes, days visited never decreases, queued intention edits win over the server copy, and comfort follows the server unless a local comfort update is still queued. `SanctuaryStateHolder.applyReconciled` applies the result and keeps audio off.
- **Breath cadence engine** (`BreathCadenceEngine`, `BreathSessionClock`): reproduces ritual-stream phase timing for the built-in presets (Lotus Breath, Box Breath, Evening Unwind, Soft Ripple), including rest phases and skipped zero-length holds, with a pausable session clock and lotus openness curve.
- **Ritual schedule evaluator** (`RitualScheduleEvaluator`): offline equivalent of `POST /api/v1/schedules/evaluate`, with overnight quiet hours, deferred ritual times, and IANA time zones.
- **Sync status coordinator** (`SyncStatusCoordinator`, `SyncStatusReducer`): the same state machine as the Swift companion, tracking idle, syncing, offline-queued, conflict, and error-with-backoff states plus the last successful sync time. Automatic retries wait for exponential backoff (2s doubling up to 2 minutes), a manual retry can run sooner, and nothing syncs while offline or while a conflict is unresolved. `SyncStatusPresentation` in `com.glowpond.ui` produces the same gentle status text, and `SyncStatusViewModel` exposes it for Compose or Views, including a **Try now** retry.

HTTP access goes through the `HTTPTransport` interface, so the clients can be tested with stubbed responses. Client calls are synchronous and should run off the Android main thread. The live contract tests run only when `GLOWPOND_LIVE_SANCTUARY_URL` and `GLOWPOND_LIVE_RITUAL_URL` point at running services:

```bash
cd mobile/android
gradle test

# Optional: verify against locally running services
GLOWPOND_LIVE_SANCTUARY_URL=http://127.0.0.1:8090 \
GLOWPOND_LIVE_RITUAL_URL=http://127.0.0.1:8091 \
gradle test --tests 'com.glowpond.core.LiveServiceContractTest'
```

## Sanctuary Sync & Reflection API

`services/sanctuary-api/` provides a zero-dependency Python 3 + SQLite service (`http.server` + `sqlite3`) for self-hosted deployments and cross-device sync across the web app, Swift iOS/macOS companion, and Kotlin Android companion:

- **Profiles & Comfort:** `GET/POST /api/v1/profiles`, `GET /api/v1/profiles/{id}`, `PUT /api/v1/profiles/{id}/comfort`.
- **Lotus Sessions & Reflections:** `GET/POST /api/v1/profiles/{id}/sessions` (accumulates daily calm time and updates `days_visited`) and `GET/POST /api/v1/profiles/{id}/reflections` (gentle mood-tagged notes).
- **Cross-Device Sync & Export:** `POST /api/v1/profiles/{id}/sync` returns a deterministic SHA-256 `ETag` and supports `If-None-Match` / `304 Not Modified` responses; `GET /api/v1/profiles/{id}/export` downloads a portable JSON backup.
- **Health probes:** `GET /healthz` and `GET /readyz`.
- **Idempotent writes:** mutating endpoints accept an optional `Idempotency-Key` header. The key, a fingerprint of the request, and the response are stored in SQLite (`db/migrations/005_idempotency_keys.sql`); identical retries replay the stored response with `Idempotency-Replayed: true`, reuse of a key with a different request returns `422`, and a retry that overlaps the original request returns `409`. Stored keys expire after 24 hours (`GLOWPOND_IDEMPOTENCY_TTL_SECONDS`).


## Ritual Stream & Breath Cadence

`services/ritual-stream/` is a zero-dependency Go 1.22 service (default port `8091`) for guided breath cadences, in-memory breath sessions, sanctuary pulse stats, and quiet-hours ritual reminders:

- **Breath presets:** `GET /api/v1/presets` lists `lotus-4-4-6`, `box-4-4-4-4`, `evening-4-7-8`, and `soft-ripple-5-5`.
- **Sessions & pulse:** `GET/POST /api/v1/sessions`, `GET /api/v1/sessions/{id}`, `POST /api/v1/sessions/{id}/complete`, and `GET /api/v1/pulse` (active sessions, completed sessions, and total mindful minutes).
- **Phase stream:** `GET /api/v1/sessions/{id}/stream` sends Server-Sent Events named `phase` and a final `complete` event. `?max_events=N` ends the stream early.
- **Quiet hours:** `POST /api/v1/schedules/evaluate` checks a timestamp and IANA timezone against overnight quiet hours such as `22:00`-`07:00`, and returns `should_notify`, `in_quiet_hours`, and `next_window_utc`.
- **Health probe:** `GET /healthz`.

## Pond Acoustics & Chime Sequencer

`services/pond-acoustics/` is a zero-dependency Rust service (default port `8092`) for deterministic pentatonic lotus chimes, water-ripple PCM WAV synthesis, timed chime sequences, and sanctuary listening telemetry:

- **Soundscape presets:** `GET /api/v1/presets` lists `morning-mist`, `koi-lantern`, `rain-on-lilypad`, and `twilight-bells` with harmonic scale, BPM, reverb decay, and lotus mood tags.
- **WAV previews:** `GET /api/v1/presets/{slug}/preview.wav` synthesizes a playable 16-bit PCM WAV chime preview (`Content-Type: audio/wav`, `X-Acoustic-Checksum`).
- **Sequence planning:** `POST /api/v1/sequences/plan` returns a deterministic timed chime and ripple sequence for a breath cadence, duration, and preset.
- **Listening telemetry:** `GET /api/v1/telemetry` and `POST /api/v1/telemetry/sessions` track in-memory (optionally JSONL-backed) listening sessions and preset popularity.
- **CLI:** `--presets`, `--render-wav <preset> <output.wav> [--seconds N]`, `--plan <preset> <seconds>`, and `--serve [--port 8092]`.
- **Health probe:** `GET /healthz`.

## Local storage schema

`db/schema.sql` defines a SQLite-compatible schema for storing sanctuary profiles, comfort preferences, gentle daily intentions, lotus sessions, and sound presets, along with a `v_lotus_progress` view that calculates daily bloom stages. `db/migrations/002_sync_journal.sql` adds `reflection_notes`, `sync_checkpoints`, and the `v_weekly_sanctuary_summary` view. `db/migrations/003_ritual_schedules.sql` adds `breath_presets`, `ritual_schedules` (timezone and quiet-hours window), and `ritual_sessions`, and seeds the default calm breath presets. `db/migrations/004_soundscape_presets.sql` adds `soundscape_presets`, `chime_sequence_rules`, `ambient_listening_sessions`, and the `v_soundscape_popularity` view, and seeds the four ambient soundscape presets. `db/migrations/005_idempotency_keys.sql` adds the `idempotency_keys` table used for safe retries of sanctuary writes. `db/seed.sql` provides gentle sample records.

## Running locally & self-hosting

- **macOS / Linux:** `./scripts/dev.sh` serves `web/` on port `8080`, `./scripts/dev.sh api` starts the Sanctuary Sync API on port `8090`, `./scripts/dev.sh ritual-stream` starts the Ritual Stream service on port `8091`, `./scripts/dev-acoustics.sh serve` starts Pond Acoustics on port `8092`, `./scripts/dev.sh test-api` runs the API test suite, `./scripts/dev.sh test-ritual-stream` runs the Ritual Stream tests, `./scripts/dev-acoustics.sh test` runs the Pond Acoustics tests, `./scripts/dev.sh validate-sql` checks the SQLite schema and migrations, and `./scripts/dev.sh check` runs all local validations.
- **Windows:** `scripts\dev.bat serve` serves `web/` locally, `scripts\dev.bat api` starts the Sanctuary Sync API, `scripts\dev.bat ritual-stream` starts the Ritual Stream service, `scripts\dev-acoustics.bat serve` starts Pond Acoustics, `scripts\dev.bat test-api` runs the API tests, `scripts\dev.bat test-ritual-stream` runs the Ritual Stream tests, `scripts\dev-acoustics.bat test` runs the Pond Acoustics tests, or `scripts\dev.bat docker` starts the container stack.
- **Docker Compose:** `docker compose up --build` runs the non-root Nginx web container (`http://localhost:8080`), the Python Sanctuary Sync API (`http://localhost:8090`) backed by a shared `glowpond-data` volume, the Go Ritual Stream service (`http://localhost:8091`), and the Rust Pond Acoustics service (`http://localhost:8092`).
- **Kubernetes:** `kubectl apply -k k8s/` deploys the Kustomize manifests for `glowpond-web`, `glowpond-api`, `glowpond-ritual-stream`, and `glowpond-pond-acoustics` (`k8s/configmap.yaml`, `k8s/deployment.yaml`, `k8s/service.yaml`, `k8s/api-deployment.yaml`, `k8s/api-service.yaml`, `k8s/ritual-stream-deployment.yaml`, `k8s/ritual-stream-service.yaml`, `k8s/pond-acoustics-deployment.yaml`, `k8s/pond-acoustics-service.yaml`) with non-root security contexts, resource limits, and health probes.

## License

MIT
