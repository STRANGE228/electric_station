"""Аутентификация, сессии, CSRF и разграничение доступа (RBAC)."""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import secrets
from dataclasses import dataclass, field
from datetime import datetime
from typing import Any, Iterable

import asyncpg
from fastapi import Depends, Request
from itsdangerous import BadSignature, SignatureExpired, URLSafeTimedSerializer

from . import config, db

PBKDF2_ITERATIONS = 120_000
_signer = URLSafeTimedSerializer(config.SECRET_KEY, salt="chargeops-session")


# --------------------------------------------------------------------------- #
# Пароли
# --------------------------------------------------------------------------- #

def hash_password(password: str) -> str:
    """PBKDF2-SHA256. Формат: $pbkdf2-sha256$<iters>$<salt>$<hash>."""
    salt = secrets.token_bytes(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, PBKDF2_ITERATIONS)
    return "$pbkdf2-sha256${}${}${}".format(
        PBKDF2_ITERATIONS,
        base64.b64encode(salt).decode(),
        base64.b64encode(digest).decode(),
    )


def verify_password(password: str, stored: str | None) -> bool:
    if not stored or not stored.startswith("$pbkdf2-sha256$"):
        return False
    try:
        _, _, iterations, salt_b64, hash_b64 = stored.split("$")
        salt = base64.b64decode(salt_b64)
        expected = base64.b64decode(hash_b64)
        digest = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, int(iterations))
        return hmac.compare_digest(digest, expected)
    except Exception:
        return False


# --------------------------------------------------------------------------- #
# Сессия в подписанной cookie
# --------------------------------------------------------------------------- #

def new_session(user_id: int) -> tuple[str, str]:
    """Возвращает (значение cookie, csrf-токен)."""
    csrf = secrets.token_urlsafe(24)
    token = _signer.dumps({"uid": user_id, "csrf": csrf})
    return token, csrf


def read_session(request: Request) -> dict[str, Any] | None:
    raw = request.cookies.get(config.SESSION_COOKIE)
    if not raw:
        return None
    try:
        return _signer.loads(raw, max_age=config.SESSION_MAX_AGE)
    except (BadSignature, SignatureExpired):
        return None


# --------------------------------------------------------------------------- #
# Текущий пользователь
# --------------------------------------------------------------------------- #

class AuthRequired(Exception):
    """Нет сессии или пользователь заблокирован — обработчик редиректит на /login."""


class Forbidden(Exception):
    """Роль/права не позволяют открыть раздел — 403."""


@dataclass
class User:
    id: int
    email: str
    full_name: str | None
    role: str
    status: str
    partner_id: int | None
    permissions: dict[str, bool] = field(default_factory=dict)
    region: str | None = None
    partner_name: str | None = None

    @property
    def is_admin(self) -> bool:
        return self.role == "ADMIN"

    @property
    def is_partner_owner(self) -> bool:
        return self.role == "PARTNER"

    @property
    def is_staff(self) -> bool:
        return self.role == "CLIENT" and self.partner_id is not None

    @property
    def display_name(self) -> str:
        return self.full_name or self.email

    @property
    def cabinet(self) -> str:
        return "admin" if self.is_admin else "partner"

    def can(self, permission: str) -> bool:
        """Владелец-партнёр может всё, сотрудник — по матрице прав."""
        if self.is_admin:
            return True
        if self.is_partner_owner:
            return True
        return bool(self.permissions.get(permission))

    @property
    def scope_partner_id(self) -> int | None:
        """Идентификатор партнёра, данные которого видит пользователь."""
        if self.is_partner_owner:
            return self.id
        return self.partner_id


async def _load_user(user_id: int) -> User | None:
    row = await db.fetchrow(
        """
        SELECT u.*, p.full_name AS partner_name
          FROM users u
          LEFT JOIN users p ON p.id = u.partner_id
         WHERE u.id = $1
        """,
        user_id,
    )
    if row is None or row["status"] == "BLOCKED":
        return None
    perms = row["permissions"] or {}
    if isinstance(perms, str):
        perms = json.loads(perms)
    return User(
        id=row["id"],
        email=row["email"],
        full_name=row["full_name"],
        role=row["role"],
        status=row["status"],
        partner_id=row["partner_id"],
        permissions=perms,
        region=row["region"],
        partner_name=row["partner_name"],
    )


async def current_user(request: Request) -> User:
    user = getattr(request.state, "user", None)
    if user is not None:
        return user
    session = read_session(request)
    if not session:
        raise AuthRequired()
    user = await _load_user(int(session["uid"]))
    if user is None:
        raise AuthRequired()
    request.state.user = user
    request.state.csrf = session.get("csrf", "")
    return user


def require_roles(*roles: str):
    async def dependency(user: User = Depends(current_user)) -> User:
        if user.role not in roles:
            raise Forbidden()
        return user

    return dependency


admin_only = require_roles("ADMIN")


def require_perm(permission: str):
    """Зависимость для разделов ЛК Партнёра с учётом прав сотрудника."""

    async def dependency(user: User = Depends(current_user)) -> User:
        if not user.can(permission):
            raise Forbidden()
        return user

    return dependency


def csrf_ok(request: Request, form_csrf: str | None) -> bool:
    expected = getattr(request.state, "csrf", None)
    if not expected:
        return False
    return form_csrf == expected


async def verify_csrf(request: Request) -> None:
    """Зависимость FastAPI: проверяет CSRF-токен во всех POST с активной сессией.

    Форма читается здесь же; дальше обработчик получает её из кэша Starlette,
    поэтому `await request.form()` в роутере безопасен.
    """
    if request.method != "POST":
        return
    session = read_session(request)
    if not session:
        return  # POST /login — сессии ещё нет
    form = await request.form()
    if form.get("csrf") != session.get("csrf"):
        raise Forbidden()


# --------------------------------------------------------------------------- #
# Аудит
# --------------------------------------------------------------------------- #

async def audit(
    user: User | None,
    action: str,
    entity_type: str,
    entity_id: int | None = None,
    old: dict | None = None,
    new: dict | None = None,
    request: Request | None = None,
    conn: asyncpg.Connection | None = None,
) -> None:
    ip = None
    if request is not None and request.client:
        ip = request.client.host
    sql = """
        INSERT INTO audit_logs (user_id, action, entity_type, entity_id, old_value, new_value, ip_address)
        VALUES ($1, $2, $3, $4, $5::jsonb, $6::jsonb, $7::inet)
    """
    args = (
        user.id if user else None,
        action,
        entity_type,
        entity_id,
        old,
        new,
        ip,
    )
    if conn is not None:
        await conn.execute(sql, *args)
    else:
        await db.execute(sql, *args)
