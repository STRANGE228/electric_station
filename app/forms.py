"""Разбор HTML-форм (request.form()) без дублирования кода в роутерах."""
from __future__ import annotations

from datetime import date, datetime, time
from decimal import Decimal, InvalidOperation
from typing import Any

from starlette.datastructures import FormData


def get(form: FormData, key: str, default: str | None = None) -> str | None:
    value = form.get(key)
    if value is None:
        return default
    value = str(value).strip()
    return value if value else default


def req(form: FormData, key: str) -> str:
    value = get(form, key)
    if not value:
        raise ValueError(f"Поле «{key}» обязательно")
    return value


def num(form: FormData, key: str, default: Decimal | None = None) -> Decimal | None:
    raw = get(form, key)
    if raw is None:
        return default
    try:
        return Decimal(raw.replace(",", ".").replace(" ", ""))
    except (InvalidOperation, AttributeError):
        return default


def integer(form: FormData, key: str, default: int | None = None) -> int | None:
    raw = get(form, key)
    if raw is None:
        return default
    try:
        return int(raw)
    except ValueError:
        return default


def boolean(form: FormData, key: str) -> bool:
    return get(form, key) in {"1", "on", "true", "yes"}


def date_(form: FormData, key: str) -> date | None:
    raw = get(form, key)
    if not raw:
        return None
    try:
        return date.fromisoformat(raw)
    except ValueError:
        return None


def datetime_(form: FormData, key: str) -> datetime | None:
    raw = get(form, key)
    if not raw:
        return None
    try:
        return datetime.fromisoformat(raw)
    except ValueError:
        return None


def list_(form: FormData, key: str) -> list[str]:
    return [str(v) for v in form.getlist(key) if str(v)]


def time_(form: FormData, key: str) -> time | None:
    """Поле <input type="time"> -> datetime.time."""
    raw = get(form, key)
    if not raw:
        return None
    try:
        return time.fromisoformat(raw)
    except ValueError:
        return None
