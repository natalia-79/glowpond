"""SQLite connection management and schema/migration bootstrap."""

from __future__ import annotations

import pathlib
import sqlite3


def resolve_db_dir(db_dir: pathlib.Path | None = None) -> pathlib.Path:
    if db_dir is not None:
        return db_dir
    here = pathlib.Path(__file__).resolve()
    for parent in here.parents:
        candidate = parent / "db"
        if (candidate / "schema.sql").is_file():
            return candidate
    raise FileNotFoundError("Could not locate db/schema.sql in parent directories")


def open_connection(db_path: str | pathlib.Path) -> sqlite3.Connection:
    path_str = str(db_path)
    if path_str != ":memory:":
        pathlib.Path(path_str).parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(path_str, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON;")
    if path_str != ":memory:":
        conn.execute("PRAGMA journal_mode = WAL;")
        conn.execute("PRAGMA busy_timeout = 5000;")
    return conn


def bootstrap_database(
    conn: sqlite3.Connection,
    *,
    db_dir: pathlib.Path | None = None,
    seed: bool = False,
) -> None:
    sql_dir = resolve_db_dir(db_dir)
    schema_sql = (sql_dir / "schema.sql").read_text(encoding="utf-8")
    conn.executescript(schema_sql)

    migrations_dir = sql_dir / "migrations"
    if migrations_dir.is_dir():
        for migration in sorted(migrations_dir.glob("*.sql")):
            conn.executescript(migration.read_text(encoding="utf-8"))

    if seed:
        existing = conn.execute("SELECT COUNT(*) FROM sanctuary_profiles").fetchone()[0]
        if existing == 0:
            seed_sql = (sql_dir / "seed.sql").read_text(encoding="utf-8")
            conn.executescript(seed_sql)
    conn.commit()
