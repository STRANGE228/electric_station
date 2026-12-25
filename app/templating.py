"""Jinja2: окружение, фильтры форматирования, вспомогательный render()."""
from __future__ import annotations

from datetime import date, datetime, timedelta, timezone
from decimal import Decimal
from typing import Any
from urllib.parse import urlencode
from zoneinfo import ZoneInfo

from fastapi import Request
from fastapi.responses import RedirectResponse
from fastapi.templating import Jinja2Templates

from . import config
from .security import User

# Смещения известных зон — страховка на случай, если в системе нет базы IANA
# (на Windows пакет tzdata не устанавливается вместе с Python).
_FALLBACK_OFFSETS = {"Europe/Moscow": 3, "Europe/Kaliningrad": 2, "Asia/Yekaterinburg": 5,
                     "Asia/Novosibirsk": 7, "Asia/Vladivostok": 10}


def resolve_timezone(name: str):
    """ZoneInfo, если есть база IANA; иначе фиксированное смещение, но приложение работает."""
    try:
        return ZoneInfo(name)
    except Exception:
        pass
    try:
        return ZoneInfo("UTC")
    except Exception:
        pass
    hours = _FALLBACK_OFFSETS.get(name, 0)
    print(
        f"[warn] Часовой пояс {name!r} не найден: нет базы IANA. "
        f"Использую фиксированное смещение UTC{hours:+d}. "
        f"Установите пакет tzdata: pip install tzdata",
        flush=True,
    )
    return timezone(timedelta(hours=hours), name)


TZ = resolve_timezone(config.APP_TZ)
templates = Jinja2Templates(directory=str(config.BASE_DIR / "templates"))


def _to_local(value: Any) -> Any:
    if isinstance(value, datetime):
        if value.tzinfo is None:
            return value
        return value.astimezone(TZ)
    return value


def fmt_money(value: Any) -> str:
    if value is None:
        return "—"
    if not isinstance(value, (int, float, Decimal)):
        return str(value)
    s = f"{Decimal(value):,.2f}".replace(",", " ").replace(".", ",")
    return f"{s} ₽"


def fmt_num(value: Any, digits: int = 1) -> str:
    if value is None:
        return "—"
    if not isinstance(value, (int, float, Decimal)):
        return str(value)
    q = Decimal(10) ** -digits
    s = f"{Decimal(value).quantize(q):,.{digits}f}".replace(",", " ").replace(".", ",")
    return s


def fmt_dt(value: Any, fmt: str = "%d.%m.%Y %H:%M") -> str:
    value = _to_local(value)
    if isinstance(value, datetime):
        return value.strftime(fmt)
    if isinstance(value, date):
        return value.strftime("%d.%m.%Y")
    return "—"


def fmt_date(value: Any) -> str:
    return fmt_dt(value, "%d.%m.%Y")


def fmt_time(value: Any) -> str:
    if isinstance(value, datetime):
        return _to_local(value).strftime("%H:%M")
    if hasattr(value, "strftime"):
        return value.strftime("%H:%M")
    return "—"


def fmt_duration(minutes: Any) -> str:
    if minutes is None:
        return "—"
    minutes = int(minutes)
    return f"{minutes // 60} ч {minutes % 60:02d} мин" if minutes >= 60 else f"{minutes} мин"


def perm(permissions: Any, key: str) -> bool:
    """Права сотрудника: jsonb приходит dict, но может прийти и строкой."""
    import json

    if isinstance(permissions, str):
        try:
            permissions = json.loads(permissions or "{}")
        except ValueError:
            return False
    if not isinstance(permissions, dict):
        return False
    return bool(permissions.get(key))


templates.env.filters.update(
    money=fmt_money,
    num=fmt_num,
    dt=fmt_dt,
    date=fmt_date,
    time=fmt_time,
    duration=fmt_duration,
)
templates.env.globals.update(
    app_name=config.APP_NAME,
    app_tz=config.APP_TZ,
    currency="₽",
    perm=perm,
)


def render(
    request: Request,
    template: str,
    *,
    user: User | None = None,
    status_code: int = 200,
    **context: Any,
) -> Any:
    ctx = {
        "request": request,
        "user": user,
        "csrf": getattr(request.state, "csrf", ""),
        "flash": request.query_params.get("flash"),
        "flash_level": request.query_params.get("level", "ok"),
        "path": request.url.path,
        "now": datetime.now(TZ),
    }
    ctx.update(context)
    return templates.TemplateResponse(request, template, ctx, status_code=status_code)


def to(url: str, flash: str | None = None, level: str = "ok", **params: Any) -> RedirectResponse:
    """Редирект с «мигалкой» (flash) через query-параметры."""
    query = {k: v for k, v in params.items() if v is not None}
    if flash:
        query["flash"] = flash
        query["level"] = level
    if query:
        url = f"{url}{'&' if '?' in url else '?'}{urlencode(query)}"
    return RedirectResponse(url, status_code=303)
