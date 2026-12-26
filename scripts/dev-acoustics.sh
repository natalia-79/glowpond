#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ACOUSTICS_DIR="$ROOT_DIR/services/pond-acoustics"
PORT="${ACOUSTICS_PORT:-8092}"
CMD="${1:-help}"

run_tests() {
  (cd "$ACOUSTICS_DIR" && cargo test -- --nocapture)
}

serve() {
  echo "Starting GlowPond Pond Acoustics at http://localhost:$PORT"
  (cd "$ACOUSTICS_DIR" && cargo run --quiet -- --serve --port "$PORT")
}

render_check() {
  local out="/tmp/glowpond-morning-mist-preview.wav"
  (cd "$ACOUSTICS_DIR" && cargo run --quiet -- --render-wav morning-mist "$out" --seconds 1)
  python3 - <<PY
from pathlib import Path
p = Path("$out")
data = p.read_bytes()
assert data[:4] == b"RIFF" and data[8:12] == b"WAVE", data[:12]
assert len(data) > 44
print(f"WAV OK: {p} ({len(data)} bytes)")
PY
}

case "$CMD" in
  test)
    run_tests
    ;;
  serve)
    serve
    ;;
  render)
    render_check
    ;;
  presets)
    (cd "$ACOUSTICS_DIR" && cargo run --quiet -- --presets)
    ;;
  check)
    run_tests
    render_check
    ;;
  *)
    echo "Usage: $0 [test|serve|render|presets|check]" >&2
    exit 1
    ;;
esac
