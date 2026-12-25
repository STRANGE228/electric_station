"""Тарифы: общая реализация для ЛК Администратора и ЛК Партнёра.

Фабрика build() создаёт роутер с одинаковой логикой; различаются префикс,
проверка доступа и область видимости (админ видит все тарифы, партнёр — свои).
"""
from __future__ import annotations

from typing import Callable

from fastapi import APIRouter, Depends, Request
from fastapi.responses import Response

from .. import db, forms
from ..security import User, audit
from ..templating import render, to

CURRENCIES = ("RUB", "USD", "EUR")


def build(
    prefix: str,
    cabinet: str,
    guard: Callable,
    scope: Callable[[User], int | None],
    title: str,
) -> APIRouter:
    router = APIRouter(prefix=prefix, tags=[f"{cabinet}-tariffs"])

    async def _tariffs_for(user: User) -> list:
        return await db.fetch(
            """
            SELECT t.*,
                   (SELECT count(*) FROM connector_tariffs ct
                     WHERE ct.tariff_id = t.id AND ct.is_active) AS connectors_count,
                   (SELECT count(*) FROM charging_sessions cs
                     WHERE cs.tariff_id = t.id) AS sessions_count,
                   COALESCE(u.full_name, u.email) AS author
              FROM tariffs t
              LEFT JOIN users u ON u.id = t.created_by
             WHERE ($1::bigint IS NULL OR t.created_by = $1)
             ORDER BY t.is_active DESC, t.name
            """,
            scope(user),
        )

    @router.get("")
    async def list_tariffs(request: Request, user: User = Depends(guard)) -> Response:
        tariffs = await _tariffs_for(user)
        assignments = await db.fetch(
            """
            SELECT ct.id, ct.connector_id, ct.tariff_id, ct.is_active, ct.assigned_at,
                   c.connector_number, c.connector_type, s.id AS station_id, s.name AS station_name,
                   COALESCE(p.full_name, p.email, 'Платформа') AS partner_name
              FROM connector_tariffs ct
              JOIN connectors c ON c.id = ct.connector_id
              JOIN stations s   ON s.id = c.station_id
              LEFT JOIN users p ON p.id = s.partner_id
             WHERE ($1::bigint IS NULL OR s.partner_id = $1)
             ORDER BY s.name, c.connector_number
            """,
            scope(user),
        )
        return render(
            request,
            "tariffs.html",
            user=user,
            tariffs=tariffs,
            assignments=assignments,
            cabinet=cabinet,
            title=title,
        )

    @router.get("/new")
    async def new_tariff(request: Request, user: User = Depends(guard)) -> Response:
        return render(
            request, "tariff_form.html", user=user, tariff=None,
            cabinet=cabinet, currencies=CURRENCIES, title=title,
        )

    @router.post("")
    async def create_tariff(request: Request, user: User = Depends(guard)) -> Response:
        form = await request.form()
        try:
            name = forms.req(form, "name")
        except ValueError as exc:
            return to(f"/{cabinet}/tariffs/new", str(exc), "error")
        tariff_id = await db.fetchval(
            """
            INSERT INTO tariffs (name, currency, start_fee, price_per_kwh, price_per_minute,
                                 penalty_fee, valid_from, valid_to, is_active, created_by,
                                 discount_night_percent, discount_night_from, discount_night_to,
                                 discount_frequent_percent, discount_frequent_after)
            VALUES ($1, $2, $3, $4, $5, $6, COALESCE($7, now()), $8, $9, $10, $11, $12, $13, $14, $15)
            RETURNING id
            """,
            name,
            forms.get(form, "currency", "RUB"),
            forms.num(form, "start_fee", 0),
            forms.num(form, "price_per_kwh", 0),
            forms.num(form, "price_per_minute", 0),
            forms.num(form, "penalty_fee", 0),
            forms.datetime_(form, "valid_from"),
            forms.datetime_(form, "valid_to"),
            forms.boolean(form, "is_active"),
            user.scope_partner_id or user.id,
            forms.num(form, "discount_night_percent", 0),
            forms.time_(form, "discount_night_from"),
            forms.time_(form, "discount_night_to"),
            forms.num(form, "discount_frequent_percent", 0),
            forms.integer(form, "discount_frequent_after", 0),
        )
        await audit(user, "tariff.create", "tariffs", tariff_id, None, {"name": name}, request)
        return to(f"/{cabinet}/tariffs", "Тариф создан")

    @router.get("/{tariff_id}")
    async def edit_tariff(request: Request, tariff_id: int, user: User = Depends(guard)) -> Response:
        tariff = await db.fetchrow(
            "SELECT * FROM tariffs WHERE id = $1 AND ($2::bigint IS NULL OR created_by = $2)",
            tariff_id,
            scope(user),
        )
        if tariff is None:
            return to(f"/{cabinet}/tariffs", "Тариф не найден", "error")
        connectors = await db.fetch(
            """
            SELECT c.id, c.connector_number, c.connector_type, s.name AS station_name, s.id AS station_id
              FROM connector_tariffs ct
              JOIN connectors c ON c.id = ct.connector_id
              JOIN stations s   ON s.id = c.station_id
             WHERE ct.tariff_id = $1 AND ct.is_active
             ORDER BY s.name, c.connector_number
            """,
            tariff_id,
        )
        return render(
            request, "tariff_form.html", user=user, tariff=tariff,
            connectors=connectors, cabinet=cabinet, currencies=CURRENCIES, title=title,
        )

    @router.post("/{tariff_id}")
    async def update_tariff(request: Request, tariff_id: int, user: User = Depends(guard)) -> Response:
        form = await request.form()
        old = await db.fetchrow("SELECT * FROM tariffs WHERE id = $1", tariff_id)
        if old is None:
            return to(f"/{cabinet}/tariffs", "Тариф не найден", "error")
        await db.execute(
            """
            UPDATE tariffs
               SET name = $2, currency = $3, start_fee = $4, price_per_kwh = $5,
                   price_per_minute = $6, penalty_fee = $7, valid_from = COALESCE($8, valid_from),
                   valid_to = $9, is_active = $10,
                   discount_night_percent = $11, discount_night_from = $12, discount_night_to = $13,
                   discount_frequent_percent = $14, discount_frequent_after = $15
             WHERE id = $1
            """,
            tariff_id,
            forms.req(form, "name"),
            forms.get(form, "currency", "RUB"),
            forms.num(form, "start_fee", 0),
            forms.num(form, "price_per_kwh", 0),
            forms.num(form, "price_per_minute", 0),
            forms.num(form, "penalty_fee", 0),
            forms.datetime_(form, "valid_from"),
            forms.datetime_(form, "valid_to"),
            forms.boolean(form, "is_active"),
            forms.num(form, "discount_night_percent", 0),
            forms.time_(form, "discount_night_from"),
            forms.time_(form, "discount_night_to"),
            forms.num(form, "discount_frequent_percent", 0),
            forms.integer(form, "discount_frequent_after", 0),
        )
        await audit(
            user, "tariff.update", "tariffs", tariff_id,
            {"name": old["name"], "price_per_kwh": str(old["price_per_kwh"])},
            {"name": forms.get(form, "name"), "price_per_kwh": str(forms.num(form, "price_per_kwh", 0))},
            request,
        )
        return to(f"/{cabinet}/tariffs/{tariff_id}", "Тариф сохранён")

    @router.post("/{tariff_id}/delete")
    async def delete_tariff(request: Request, tariff_id: int, user: User = Depends(guard)) -> Response:
        used = await db.fetchval(
            "SELECT count(*) FROM connector_tariffs WHERE tariff_id = $1", tariff_id
        )
        if used:
            return to(
                f"/{cabinet}/tariffs",
                "Тариф назначен коннекторам — сначала снимите его или деактивируйте",
                "error",
            )
        await db.execute("DELETE FROM tariffs WHERE id = $1", tariff_id)
        await audit(user, "tariff.delete", "tariffs", tariff_id, None, None, request)
        return to(f"/{cabinet}/tariffs", "Тариф удалён")

    return router
