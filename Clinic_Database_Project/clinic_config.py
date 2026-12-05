"""
Shared configuration helpers for the clinic Python programs.

Credentials are NEVER stored in the source code.  They are read from environment
variables, optionally loaded from a local ".env" file (see .env.example).

    CLINIC_DB_HOST      default 127.0.0.1
    CLINIC_DB_PORT      default 3306
    CLINIC_DB_USER      required
    CLINIC_DB_PASSWORD  required (may be empty for a passwordless local account)
    CLINIC_DB_NAME      default clinic_db
    CLINIC_DB_SOCKET    optional unix socket path (used instead of host/port)
"""
import os
import sys
from pathlib import Path

import pymysql

BASE_DIR = Path(__file__).resolve().parent


class ConfigError(RuntimeError):
    """Raised when the database configuration is incomplete."""


def load_env(path=None):
    """Load KEY=VALUE pairs from .env (python-dotenv if installed, otherwise a tiny parser).
    Variables that already exist in the environment are never overwritten."""
    env_file = Path(path) if path else BASE_DIR / ".env"
    if not env_file.is_file():
        return
    try:
        from dotenv import load_dotenv
        load_dotenv(env_file, override=False)
        return
    except ImportError:
        pass
    for line in env_file.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        os.environ.setdefault(key.strip(), value.strip().strip('"').strip("'"))


def get_settings(database=None):
    load_env()
    missing = [k for k in ("CLINIC_DB_USER", "CLINIC_DB_PASSWORD") if k not in os.environ]
    if missing:
        raise ConfigError(
            "Missing environment variable(s): " + ", ".join(missing) +
            ". Copy .env.example to .env and fill in your own values.")
    settings = dict(
        user=os.environ["CLINIC_DB_USER"],
        password=os.environ["CLINIC_DB_PASSWORD"],
        database=database or os.environ.get("CLINIC_DB_NAME", "clinic_db"),
        charset="utf8mb4",
        cursorclass=pymysql.cursors.DictCursor,
        connect_timeout=10,
    )
    socket = os.environ.get("CLINIC_DB_SOCKET")
    if socket:
        settings["unix_socket"] = socket
    else:
        settings["host"] = os.environ.get("CLINIC_DB_HOST", "127.0.0.1")
        settings["port"] = int(os.environ.get("CLINIC_DB_PORT", "3306"))
    return settings


def connect(database=None, autocommit=True, **overrides):
    """Open a connection; raises ConnectionError with a readable message on failure."""
    settings = get_settings(database)
    settings.update(overrides)
    try:
        return pymysql.connect(autocommit=autocommit, **settings)
    except pymysql.MySQLError as exc:
        where = settings.get("unix_socket") or f"{settings.get('host')}:{settings.get('port')}"
        raise ConnectionError(
            f"Cannot connect to MySQL at {where} as '{settings['user']}' "
            f"(database '{settings.get('database')}'): {exc}") from exc


def run_sql_script(conn, text):
    """Execute a .sql script that may contain DELIMITER directives (as the mysql client does)."""
    delimiter, buffer = ";", []
    with conn.cursor() as cur:
        for raw in text.splitlines():
            stripped = raw.strip()
            if stripped.upper().startswith("DELIMITER "):
                delimiter = stripped.split(None, 1)[1]
                continue
            if not stripped or stripped.startswith("--"):
                if buffer:
                    buffer.append(raw)
                continue
            buffer.append(raw)
            if stripped.endswith(delimiter):
                statement = "\n".join(buffer).rstrip()
                statement = statement[: -len(delimiter)].rstrip()
                if statement.strip():
                    cur.execute(statement)
                buffer = []
        leftover = "\n".join(buffer).strip()
        if leftover:
            cur.execute(leftover)


if __name__ == "__main__":
    try:
        with connect() as c, c.cursor() as cur:
            cur.execute("SELECT VERSION() AS v, DATABASE() AS db")
            print("Connection OK:", cur.fetchone())
    except (ConfigError, ConnectionError) as err:
        print("ERROR:", err, file=sys.stderr)
        sys.exit(2)
