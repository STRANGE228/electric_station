"""Настройки приложения (читаются из переменных окружения)."""
import os
import secrets
import urllib.parse
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent
PROJECT_DIR = BASE_DIR.parent

# --------------------------------------------------------------------------- #
# Подключение к PostgreSQL
#
# Приоритет: DATABASE_URL целиком, иначе — отдельные переменные PG*,
# иначе — значения по умолчанию, совпадающие с db/docker-compose.yml.
# --------------------------------------------------------------------------- #
PGHOST = os.environ.get("PGHOST", "127.0.0.1")
PGPORT = os.environ.get("PGPORT", "5432")
PGUSER = os.environ.get("PGUSER", "postgres")
PGPASSWORD = os.environ.get("PGPASSWORD", "postgres")
PGDATABASE = os.environ.get("PGDATABASE", "ev_charging")


def _dsn_from_parts() -> str:
    user = urllib.parse.quote_plus(PGUSER)
    auth = f"{user}:{urllib.parse.quote_plus(PGPASSWORD)}" if PGPASSWORD else user
    return f"postgresql://{auth}@{PGHOST}:{PGPORT}/{PGDATABASE}"


DATABASE_URL = os.environ.get("DATABASE_URL") or _dsn_from_parts()


def safe_dsn() -> str:
    """DSN без пароля — для вывода в консоль и сообщений об ошибках."""
    parts = urllib.parse.urlsplit(DATABASE_URL)
    host = parts.hostname or "?"
    port = parts.port or 5432
    user = parts.username or "?"
    db = (parts.path or "/?").lstrip("/")
    return f"postgresql://{user}:***@{host}:{port}/{db}"


APP_NAME = os.environ.get("APP_NAME", "ChargeOps")
APP_TZ = os.environ.get("APP_TZ", "Europe/Moscow")

SESSION_COOKIE = "chargeops_session"
SESSION_MAX_AGE = 8 * 60 * 60  # 8 часов


def _secret_key() -> str:
    """Секрет для подписи cookie: из окружения или из файла .secret."""
    env = os.environ.get("SECRET_KEY")
    if env:
        return env
    path = PROJECT_DIR / ".secret"
    if path.exists():
        return path.read_text(encoding="utf-8").strip()
    try:
        value = secrets.token_urlsafe(48)
        path.write_text(value, encoding="utf-8")
        return value
    except OSError:
        # Каталог только для чтения (например, смонтирован в контейнер) —
        # работаем с секретом в памяти: сессии не переживут перезапуск.
        return secrets.token_urlsafe(48)


SECRET_KEY = _secret_key()
