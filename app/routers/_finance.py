"""Платежи и отчёты: общая реализация для ЛК Администратора и Партнёра."""
from __future__ import annotations

from datetime import date, timedelta
from typing import Callable

from fastapi import APIRouter, Depends, Request
from fastapi.responses import Response

from .. import db
from ..charts import bar_chart, line_chart
from ..security import User
from ..templating import render

PAYMENTS_STATUSES = ("PENDING", "SUCCESS", "FAILED", "REFUNDED")
PAYMENT_METHODS = ("APPLE_PAY", "GOOGLE_PAY", "CARD", "PAYPAL")
CURRENCIES = ("RUB", "USD", "EUR")
REPORT_KINDS = {
    "energy": "Отчёт по потреблению электроэнергии",
    "revenue": "Отчёт по прибыли",
    "summary": "Сводный отчёт (энергия и прибыль)",
}


def build(
    prefix: str,
    cabinet: str,
    scope: Callable[[User], int | None],
    guards: dict[str, Callable],
) -> APIRouter:
    router = APIRouter(prefix=prefix, tags=[f"{cabinet}-finance"])

    # ------------------------------------------------------------------ #
    # Платежи и счета
    # ------------------------------------------------------------------ #
    @router.get("/payments")
    async def payments(
        request: Request,
        user: User = Depends(guards["payments"]),
        date_from: str | None = None,
        date_to: str | None = None,
        status: str | None = None,
        currency: str | None = None,
        method: str | None = None,
        q: str | None = None,
    ) -> Response:
        partner = scope(user)
        d1 = date.fromisoformat(date_from) if date_from else None
        d2 = date.fromisoformat(date_to) if date_to else None
        params = (partner, d1, d2, status or None, currency or None, method or None, q or None)

        rows = await db.fetch(
            """
            SELECT p.*, u.email, u.full_name
              FROM payments p
              JOIN users u ON u.id = p.user_id
             WHERE ($1::bigint IS NULL OR EXISTS (
                       SELECT 1 FROM charging_sessions cs
                         JOIN stations st ON st.id = cs.station_id
                        WHERE cs.user_id = p.user_id AND st.partner_id = $1))
               AND ($2::date IS NULL OR p.created_at >= $2::date)
               AND ($3::date IS NULL OR p.created_at < ($3::date + 1))
               AND ($4::text IS NULL OR p.status::text = $4)
               AND ($5::text IS NULL OR p.currency = $5)
               AND ($6::text IS NULL OR p.method::text = $6)
               AND ($7::text IS NULL OR u.email ILIKE '%%' || $7 || '%%' OR u.full_name ILIKE '%%' || $7 || '%%')
             ORDER BY p.created_at DESC
             LIMIT 500
            """,
            *params,
        )
        invoices = await db.fetch(
            """
            SELECT cs.id, cs.start_time, cs.end_time, cs.total_cost, cs.currency,
                   cs.payment_status, cs.status,
                   st.name AS station_name, st.id AS station_id,
                   c.connector_number, u.email, u.full_name
              FROM charging_sessions cs
              JOIN stations st  ON st.id = cs.station_id
              JOIN connectors c ON c.id = cs.connector_id
              JOIN users u      ON u.id = cs.user_id
             WHERE cs.total_cost IS NOT NULL
               AND ($1::bigint IS NULL OR st.partner_id = $1)
               AND ($2::date IS NULL OR cs.start_time >= $2::date)
               AND ($3::date IS NULL OR cs.start_time < ($3::date + 1))
               AND ($4::text IS NULL OR cs.payment_status::text = $4)
               AND ($5::text IS NULL OR cs.currency = $5)
               AND ($6::text IS NULL)
               AND ($7::text IS NULL OR u.email ILIKE '%%' || $7 || '%%' OR u.full_name ILIKE '%%' || $7 || '%%')
             ORDER BY cs.start_time DESC
             LIMIT 500
            """,
            *params,
        )
        totals = await db.fetchrow(
            """
            SELECT COALESCE(sum(p.amount) FILTER (WHERE p.status = 'SUCCESS'), 0) AS paid,
                   count(*) AS cnt
              FROM payments p
              JOIN users u ON u.id = p.user_id
             WHERE ($1::bigint IS NULL OR EXISTS (
                       SELECT 1 FROM charging_sessions cs
                         JOIN stations st ON st.id = cs.station_id
                        WHERE cs.user_id = p.user_id AND st.partner_id = $1))
               AND ($2::date IS NULL OR p.created_at >= $2::date)
               AND ($3::date IS NULL OR p.created_at < ($3::date + 1))
            """,
            partner, d1, d2,
        )

        return render(
            request,
            "payments.html",
            user=user,
            payments=rows,
            invoices=invoices,
            totals=totals,
            cabinet=cabinet,
            statuses=PAYMENTS_STATUSES,
            methods=PAYMENT_METHODS,
            currencies=CURRENCIES,
            filters={
                "date_from": date_from, "date_to": date_to, "status": status,
                "currency": currency, "method": method, "q": q,
            },
            query_string=request.url.query,
        )

    # ------------------------------------------------------------------ #
    # Отчёты
    # ------------------------------------------------------------------ #
    @router.get("/reports")
    async def reports(
        request: Request,
        user: User = Depends(guards["reports"]),
        kind: str = "energy",
        date_from: str | None = None,
        date_to: str | None = None,
    ) -> Response:
        if kind not in REPORT_KINDS:
            kind = "energy"
        today = date.today()
        d1 = date.fromisoformat(date_from) if date_from else today - timedelta(days=30)
        d2 = date.fromisoformat(date_to) if date_to else today
        partner = scope(user)

        paid_only = kind in ("revenue", "summary")
        daily = await db.fetch(
            f"""
            SELECT d.day,
                   sum(d.sessions_count)  AS sessions,
                   sum(d.energy_kwh)      AS energy,
                   sum(d.revenue)         AS revenue
              FROM v_energy_daily d
              JOIN stations s ON s.id = d.station_id
             WHERE d.day BETWEEN $1 AND $2
               AND ($3::bigint IS NULL OR s.partner_id = $3)
               {"AND d.revenue > 0" if kind == "revenue" else ""}
             GROUP BY d.day
             ORDER BY d.day
            """,
            d1, d2, partner,
        )
        by_station = await db.fetch(
            f"""
            SELECT s.id, s.name,
                   sum(d.sessions_count) AS sessions,
                   sum(d.energy_kwh)     AS energy,
                   sum(d.revenue)        AS revenue
              FROM v_energy_daily d
              JOIN stations s ON s.id = d.station_id
             WHERE d.day BETWEEN $1 AND $2
               AND ($3::bigint IS NULL OR s.partner_id = $3)
               {"AND d.revenue > 0" if kind == "revenue" else ""}
             GROUP BY s.id, s.name
             ORDER BY {"revenue" if kind != "energy" else "energy"} DESC
            """,
            d1, d2, partner,
        )
        sessions = await db.fetch(
            """
            SELECT cs.id, cs.start_time, cs.end_time, cs.total_energy_kwh, cs.total_cost,
                   cs.status, cs.payment_status, cs.currency,
                   st.name AS station_name, u.email, c.connector_number
              FROM charging_sessions cs
              JOIN stations st  ON st.id = cs.station_id
              JOIN connectors c ON c.id = cs.connector_id
              JOIN users u      ON u.id = cs.user_id
             WHERE cs.start_time >= $1::date
               AND cs.start_time < ($2::date + 1)
               AND ($3::bigint IS NULL OR st.partner_id = $3)
             ORDER BY cs.start_time DESC
             LIMIT 300
            """,
            d1, d2, partner,
        )

        total_energy = sum(float(r["energy"] or 0) for r in daily)
        total_revenue = sum(float(r["revenue"] or 0) for r in daily)
        total_sessions = sum(int(r["sessions"] or 0) for r in daily)
        chart = line_chart(
            [(r["day"].strftime("%d.%m"), float(r["energy"] if kind == "energy" else r["revenue"] or 0)) for r in daily],
            unit="кВт·ч" if kind == "energy" else "₽",
            color="#0ea5e9" if kind == "energy" else "#2563eb",
        ) if len(daily) > 1 else None
        bar = bar_chart(
            [(r["name"][:14], float((r["revenue"] if kind != "energy" else r["energy"]) or 0)) for r in reversed(by_station[:10])],
            unit="₽" if kind != "energy" else "кВт·ч",
            color="#2563eb" if kind != "energy" else "#0ea5e9",
            money=kind != "energy",
        ) if by_station else None

        return render(
            request,
            "reports.html",
            user=user,
            cabinet=cabinet,
            kind=kind,
            kinds=REPORT_KINDS,
            kind_title=REPORT_KINDS[kind],
            date_from=d1.isoformat(),
            date_to=d2.isoformat(),
            daily=daily,
            by_station=by_station,
            sessions=sessions,
            total_energy=total_energy,
            total_revenue=total_revenue,
            total_sessions=total_sessions,
            chart=chart,
            bar=bar,
        )

    return router
