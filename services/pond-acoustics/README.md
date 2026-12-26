# Pond Acoustics

Deterministic pentatonic lotus chime sequencer, PCM WAV synthesizer, and sanctuary listening telemetry for GlowPond.

Pure Rust (`std` only). Default HTTP port: `8092`.

## CLI

```bash
cargo run -- --presets
cargo run -- --render-wav morning-mist /tmp/mist.wav --seconds 3
cargo run -- --plan koi-lantern 60 --breath 10
cargo run -- --serve --port 8092
```

## HTTP API

- `GET /healthz`
- `GET /api/v1/presets`
- `GET /api/v1/presets/{slug}/preview.wav`
- `POST /api/v1/sequences/plan`
- `GET /api/v1/telemetry`
- `POST /api/v1/telemetry/sessions`

## Tests

```bash
cargo test
```
