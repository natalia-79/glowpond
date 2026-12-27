"""CLI entrypoint for the GlowPond Sanctuary Sync & Reflection API."""

from __future__ import annotations

import os
import pathlib
import signal
import sys

from .db import bootstrap_database, open_connection
from .idempotency import DEFAULT_TTL_SECONDS
from .repository import SanctuaryRepository
from .server import SanctuaryHTTPServer


def main() -> int:
    host = os.environ.get("GLOWPOND_HOST", "0.0.0.0")
    port = int(os.environ.get("GLOWPOND_PORT", "8090"))
    db_path = os.environ.get("GLOWPOND_DB_PATH", "/data/glowpond.db")
    seed = os.environ.get("GLOWPOND_SEED", "true").lower() in ("1", "true", "yes")
    cors_origin = os.environ.get("GLOWPOND_CORS_ORIGIN", "*")
    db_dir_env = os.environ.get("GLOWPOND_SQL_DIR")
    db_dir = pathlib.Path(db_dir_env) if db_dir_env else None

    conn = open_connection(db_path)
    bootstrap_database(conn, db_dir=db_dir, seed=seed)
    idempotency_ttl = int(
        os.environ.get("GLOWPOND_IDEMPOTENCY_TTL_SECONDS", str(DEFAULT_TTL_SECONDS))
    )
    repo = SanctuaryRepository(conn, idempotency_ttl_seconds=idempotency_ttl)
    repo.idempotency.purge_expired()
    server = SanctuaryHTTPServer((host, port), repo, cors_origin=cors_origin)

    def _shutdown(_signum: int, _frame: object) -> None:
        server.shutdown()

    signal.signal(signal.SIGTERM, _shutdown)
    signal.signal(signal.SIGINT, _shutdown)

    print(f"GlowPond Sanctuary API listening on http://{host}:{port} (db={db_path})", flush=True)
    try:
        server.serve_forever()
    finally:
        server.server_close()
        conn.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
