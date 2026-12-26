#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="${PORT:-8080}"
API_PORT="${API_PORT:-8090}"
RITUAL_PORT="${RITUAL_PORT:-8091}"
CMD="${1:-serve}"

validate_sql() {
  python3 - "$ROOT_DIR" <<'PY'
import pathlib, sqlite3, sys

root = pathlib.Path(sys.argv[1])
schema = (root / "db" / "schema.sql").read_text(encoding="utf-8")
seed = (root / "db" / "seed.sql").read_text(encoding="utf-8")

conn = sqlite3.connect(":memory:")
conn.executescript(schema)
migrations_dir = root / "db" / "migrations"
if migrations_dir.is_dir():
    for mig in sorted(migrations_dir.glob("*.sql")):
        conn.executescript(mig.read_text(encoding="utf-8"))
conn.executescript(seed)
rows = conn.execute("SELECT display_name, session_day, lotus_stage, progress_ratio FROM v_lotus_progress ORDER BY session_day, profile_id").fetchall()
assert len(rows) >= 3, f"Expected at least 3 progress rows, got {len(rows)}"
summary = conn.execute("SELECT display_name, total_sessions, total_calm_minutes FROM v_weekly_sanctuary_summary ORDER BY profile_id").fetchall()
assert len(summary) >= 2, f"Expected at least 2 summary rows, got {len(summary)}"
for row in rows:
    print("  ", row)
print(f"SQL validation passed ({len(rows)} progress rows, {len(summary)} summary rows).")
PY
}

test_api() {
  PYTHONPATH="$ROOT_DIR/services/sanctuary-api" python3 -m unittest discover -s "$ROOT_DIR/services/sanctuary-api/tests" -v
}

test_ritual_stream() {
  (cd "$ROOT_DIR/services/ritual-stream" && go test -race -v ./...)
}

run_checks() {
  echo "Checking web/manifest.json..."
  python3 -c 'import json, pathlib, sys; json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))' "$ROOT_DIR/web/manifest.json"
  if command -v node >/dev/null 2>&1; then
    echo "Checking web/js/pond.js syntax..."
    node --check "$ROOT_DIR/web/js/pond.js"
  fi
  echo "Validating SQL schema, migrations, and seed data..."
  validate_sql
  echo "Running Sanctuary Sync API tests..."
  test_api
  if command -v go >/dev/null 2>&1; then
    echo "Running Ritual Stream tests..."
    test_ritual_stream
  fi
}

case "$CMD" in
  serve)
    echo "Serving GlowPond at http://localhost:$PORT"
    exec python3 -m http.server "$PORT" --directory "$ROOT_DIR/web"
    ;;
  api)
    echo "Starting GlowPond Sanctuary API at http://localhost:$API_PORT"
    export GLOWPOND_PORT="$API_PORT"
    export GLOWPOND_DB_PATH="${GLOWPOND_DB_PATH:-/tmp/glowpond.db}"
    export PYTHONPATH="$ROOT_DIR/services/sanctuary-api"
    exec python3 -m sanctuary_api
    ;;
  test-api)
    test_api
    ;;
  ritual-stream)
    echo "Starting GlowPond Ritual Stream at http://localhost:$RITUAL_PORT"
    export PORT="$RITUAL_PORT"
    cd "$ROOT_DIR/services/ritual-stream"
    exec go run ./cmd/ritual-stream
    ;;
  test-ritual-stream)
    test_ritual_stream
    ;;
  validate-sql)
    validate_sql
    ;;
  check)
    run_checks
    ;;
  *)
    echo "Usage: $0 [serve|api|ritual-stream|test-api|test-ritual-stream|validate-sql|check]" >&2
    exit 1
    ;;
esac
