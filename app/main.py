"""Точка входа FastAPI: сборка приложения, обработчики ошибок, статика."""
from __future__ import annotations

import os
from contextlib import asynccontextmanager

from fastapi import Depends, FastAPI, Request
from fastapi.responses import HTMLResponse, RedirectResponse, Response
from fastapi.staticfiles import StaticFiles

from . import config, db
from .security import AuthRequired, Forbidden, read_session, verify_csrf
from .templating import render

from .routers import (
    admin_dashboard,
    admin_finance,
    admin_partners,
    admin_sessions,
    admin_stations,
    admin_tariffs,
    admin_users,
    auth,
    exports,
    partner,
)


@asynccontextmanager
async def lifespan(app: FastAPI):
    try:
        await db.connect()
    except Exception as exc:  # БД выключена, нет базы/пароля, другой порт
        db.print_connection_hint(exc)
        raise RuntimeError(
            "PostgreSQL недоступен: проверьте запущен ли сервер и строку подключения "
            "(подсказка выше, app/README.md)"
        ) from None
    yield
    await db.close()


app = FastAPI(title=config.APP_NAME, lifespan=lifespan, docs_url="/api/docs", redoc_url=None)
app.mount("/static", StaticFiles(directory=str(config.BASE_DIR / "static")), name="static")


@app.middleware("http")
async def session_middleware(request: Request, call_next) -> Response:
    """Декодирует сессию один раз и делает csrf-токен доступным шаблонам.

    Тело запроса здесь НЕ читается: иначе POST-формы придут в обработчик пустыми.
    Проверка CSRF вынесена в зависимость verify_csrf (см. security.py).
    """
    session = read_session(request)
    request.state.session = session
    request.state.csrf = (session or {}).get("csrf", "")
    return await call_next(request)


@app.exception_handler(AuthRequired)
async def auth_required_handler(request: Request, exc: AuthRequired) -> Response:
    if request.url.path.startswith(("/api/", "/exports/")):
        return Response("Требуется авторизация", status_code=401)
    return RedirectResponse(f"/login?next={request.url.path}", status_code=303)


@app.exception_handler(Forbidden)
async def forbidden_handler(request: Request, exc: Forbidden) -> Response:
    session = getattr(request.state, "session", None)
    user = getattr(request.state, "user", None)
    return render(
        request,
        "error.html",
        user=user,
        status_code=403,
        title="Доступ запрещён",
        message="У вашей учётной записи нет прав на этот раздел. Обратитесь к администратору платформы.",
        logged_in=bool(session),
    )


@app.get("/health")
async def health() -> dict[str, str]:
    await db.fetchval("SELECT 1")
    return {"status": "ok"}


@app.get("/", include_in_schema=False)
async def index(request: Request) -> Response:
    session = getattr(request.state, "session", None)
    if not session:
        return RedirectResponse("/login", status_code=303)
    from .security import _load_user  # локальный импорт, чтобы не плодить зависимости

    user = await _load_user(int(session["uid"]))
    if user is None:
        return RedirectResponse("/login", status_code=303)
    return RedirectResponse(f"/{user.cabinet}", status_code=303)


for module in (
    auth,
    admin_dashboard,
    admin_stations,
    admin_sessions,
    admin_tariffs,
    admin_finance,
    admin_partners,
    admin_users,
    partner,
    exports,
):
    app.include_router(module.router, dependencies=[Depends(verify_csrf)])
