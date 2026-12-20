#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="${PORT:-8080}"
CMD="${1:-serve}"

validate_sql() {
  python3 - "$ROOT_DIR" <<'PY'
import pathlib, sqlite3, sys

root = pathlib.Path(sys.argv[1])
schema = (root / "db" / "schema.sql").read_text(encoding="utf-8")
seed = (root / "db" / "seed.sql").read_text(encoding="utf-8")

conn = sqlite3.connect(":memory:")
conn.executescript(schema)
conn.executescript(seed)
rows = conn.execute("SELECT display_name, session_day, lotus_stage, progress_ratio FROM v_lotus_progress ORDER BY session_day, profile_id").fetchall()
assert len(rows) >= 3, f"Expected at least 3 progress rows, got {len(rows)}"
for row in rows:
    print("  ", row)
print(f"SQL validation passed ({len(rows)} rows in v_lotus_progress).")
PY
}

run_checks() {
  echo "Checking web/manifest.json..."
  python3 -c 'import json, pathlib, sys; json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))' "$ROOT_DIR/web/manifest.json"
  if command -v node >/dev/null 2>&1; then
    echo "Checking web/js/pond.js syntax..."
    node --check "$ROOT_DIR/web/js/pond.js"
  fi
  echo "Validating SQL schema and seed data..."
  validate_sql
}

case "$CMD" in
  serve)
    echo "Serving GlowPond at http://localhost:$PORT"
    exec python3 -m http.server "$PORT" --directory "$ROOT_DIR/web"
    ;;
  validate-sql)
    validate_sql
    ;;
  check)
    run_checks
    ;;
  *)
    echo "Usage: $0 [serve|validate-sql|check]" >&2
    exit 1
    ;;
esac
