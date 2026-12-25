"""Вход, выход, смена собственного пароля."""
from __future__ import annotations

from fastapi import APIRouter, Form, Request
from fastapi.responses import RedirectResponse, Response

from .. import config, db
from ..security import (
    AuthRequired,
    User,
    current_user,
    hash_password,
    new_session,
    verify_password,
)
from ..templating import render, to

router = APIRouter(tags=["auth"])


@router.get("/login")
async def login_form(request: Request, next: str | None = None) -> Response:
    session = getattr(request.state, "session", None)
    if session:
        return RedirectResponse("/", status_code=303)
    return render(request, "login.html", next=next or "")


@router.post("/login")
async def login(
    request: Request,
    email: str = Form(...),
    password: str = Form(...),
    next: str = Form(""),
) -> Response:
    row = await db.fetchrow(
        "SELECT id, email, password_hash, status, role FROM users WHERE lower(email) = lower($1)",
        email.strip(),
    )
    if row is None or not verify_password(password, row["password_hash"]):
        return render(
            request,
            "login.html",
            status_code=400,
            error="Неверный e-mail или пароль.",
            email=email,
            next=next,
        )
    if row["status"] == "BLOCKED":
        return render(
            request,
            "login.html",
            status_code=403,
            error="Учётная запись заблокирована. Обратитесь в поддержку.",
            email=email,
            next=next,
        )
    if row["status"] == "INACTIVE":
        return render(
            request,
            "login.html",
            status_code=403,
            error="Учётная запись отключена. Обратитесь к администратору.",
            email=email,
            next=next,
        )

    token, _csrf = new_session(row["id"])
    target = next if next and next.startswith("/") else ("/admin" if row["role"] == "ADMIN" else "/partner")
    response = RedirectResponse(target, status_code=303)
    response.set_cookie(
        config.SESSION_COOKIE,
        token,
        max_age=config.SESSION_MAX_AGE,
        httponly=True,
        samesite="lax",
    )
    await db.execute(
        "UPDATE users SET updated_at = now() WHERE id = $1", row["id"]
    )
    return response


@router.post("/logout")
async def logout() -> Response:
    response = RedirectResponse("/login", status_code=303)
    response.delete_cookie(config.SESSION_COOKIE)
    return response


@router.get("/profile")
async def profile(request: Request, user: User = None) -> Response:  # type: ignore[assignment]
    user = await current_user(request)
    row = await db.fetchrow("SELECT * FROM users WHERE id = $1", user.id)
    return render(request, "profile.html", user=user, profile=row)


@router.post("/profile/password")
async def change_password(
    request: Request,
    current_password: str = Form(...),
    new_password: str = Form(...),
    repeat_password: str = Form(...),
) -> Response:
    user = await current_user(request)
    if new_password != repeat_password:
        return to("/profile", "Пароли не совпадают", "error")
    if len(new_password) < 8:
        return to("/profile", "Пароль должен быть не короче 8 символов", "error")
    row = await db.fetchrow("SELECT password_hash FROM users WHERE id = $1", user.id)
    if not verify_password(current_password, row["password_hash"]):
        return to("/profile", "Текущий пароль неверен", "error")
    await db.execute(
        "UPDATE users SET password_hash = $2 WHERE id = $1",
        user.id,
        hash_password(new_password),
    )
    return to("/profile", "Пароль изменён")
