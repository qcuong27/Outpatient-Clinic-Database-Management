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
