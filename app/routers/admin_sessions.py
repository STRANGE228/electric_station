"""ЛК Администратора: сессии зарядки (таблица + график)."""
from __future__ import annotations

from datetime import date

from fastapi import APIRouter, Depends, Request
from fastapi.responses import Response

from .. import db
from ..charts import bar_chart, line_chart
from ..security import User, admin_only
from ..templating import render, to

router = APIRouter(prefix="/admin/sessions", tags=["admin-sessions"])

STATUSES = ("PENDING", "ACTIVE", "COMPLETED", "FAILED", "CANCELLED")
CONNECTOR_TYPES = ("TYPE1", "TYPE2", "CCS", "CHADEMO")

_FILTER_SQL = """
       ($1::bigint IS NULL OR cs.station_id = $1)
   AND ($2::text IS NULL OR cs.status::text = $2)
   AND ($3::text IS NULL OR c.connector_type::text = $3)
   AND ($4::numeric IS NULL OR c.power_kw >= $4)
   AND ($5::date IS NULL OR cs.start_time >= $5::date)
   AND ($6::date IS NULL OR cs.start_time < ($6::date + 1))
   AND ($7::text IS NULL OR u.email ILIKE '%%' || $7 || '%%'
        OR u.full_name ILIKE '%%' || $7 || '%%')
"""


async def _session_rows(params: tuple, active_only: bool) -> list:
    status_cond = "AND cs.status = 'ACTIVE'" if active_only else ""
    return await db.fetch(
        f"""
        SELECT cs.id, cs.start_time, cs.end_time, cs.status, cs.payment_status,
               cs.total_energy_kwh, cs.total_cost, cs.currency,
               st.id AS station_id, st.name AS station_name, st.address,
               c.connector_number, c.connector_type, c.power_kw,
               u.full_name AS user_name, u.email AS user_email,
               t.name AS tariff_name,
               round(EXTRACT(EPOCH FROM (COALESCE(cs.end_time, now()) - cs.start_time)) / 60.0, 1)
                   AS minutes
          FROM charging_sessions cs
          JOIN stations st  ON st.id = cs.station_id
          JOIN connectors c ON c.id = cs.connector_id
          JOIN users u      ON u.id = cs.user_id
          LEFT JOIN tariffs t ON t.id = cs.tariff_id
         WHERE {_FILTER_SQL} {status_cond}
         ORDER BY cs.start_time DESC
         LIMIT 300
        """,
        *params,
    )


async def _daily_series(params: tuple, active_only: bool, kind: str) -> list[tuple[str, float]]:
    status_cond = "AND cs.status = 'ACTIVE'" if active_only else ""
    column = "sum(cs.total_cost)" if kind == "revenue" else "sum(cs.total_energy_kwh)"
    rows = await db.fetch(
        f"""
        SELECT to_char(date_trunc('day', cs.start_time), 'DD.MM') AS label,
               COALESCE({column}, 0) AS value
          FROM charging_sessions cs
          JOIN stations st  ON st.id = cs.station_id
          JOIN connectors c ON c.id = cs.connector_id
          JOIN users u      ON u.id = cs.user_id
         WHERE {_FILTER_SQL} {status_cond}
         GROUP BY 1, date_trunc('day', cs.start_time)
         ORDER BY date_trunc('day', cs.start_time)
        """,
        *params,
    )
    return [(r["label"], float(r["value"])) for r in rows]


@router.get("")
async def sessions_list(
    request: Request,
    user: User = Depends(admin_only),
    station: int | None = None,
    status: str | None = None,
    ctype: str | None = None,
    min_power: str | None = None,
    date_from: str | None = None,
    date_to: str | None = None,
    q: str | None = None,
) -> Response:
    params = (
        station,
        status or None,
        ctype or None,
        float(min_power) if min_power else None,
        date.fromisoformat(date_from) if date_from else None,
        date.fromisoformat(date_to) if date_to else None,
        q or None,
    )
    rows = await _session_rows(params, active_only=False)
    energy = await _daily_series(params, False, "energy")
    revenue = await _daily_series(params, False, "revenue")

    stations = await db.fetch("SELECT id, name FROM stations ORDER BY name")
    return render(
        request,
        "sessions.html",
        user=user,
        sessions=rows,
        stations=stations,
        statuses=STATUSES,
        connector_types=CONNECTOR_TYPES,
        filters={
            "station": station, "status": status, "ctype": ctype, "min_power": min_power,
            "date_from": date_from, "date_to": date_to, "q": q,
        },
        energy_chart=line_chart(energy, unit="кВт·ч", color="#0ea5e9") if energy else None,
        revenue_chart=bar_chart(revenue, unit="₽", color="#2563eb", money=True) if revenue else None,
        cabinet="admin",
        active_only=False,
        total_energy=sum(v for _, v in energy),
        total_revenue=sum(v for _, v in revenue),
    )


@router.get("/active")
async def sessions_active(request: Request, user: User = Depends(admin_only)) -> Response:
    rows = await db.fetch(
        """
        SELECT s.*, st.name AS station_name, st.address
          FROM v_active_sessions s
          JOIN stations st ON st.id = s.station_id
         ORDER BY s.start_time
        """
    )
    return render(request, "sessions_active.html", user=user, sessions=rows, cabinet="admin")


@router.get("/{session_id}")
async def session_detail(request: Request, session_id: int, user: User = Depends(admin_only)) -> Response:
    session = await db.fetchrow("SELECT * FROM v_session_details WHERE id = $1", session_id)
    if session is None:
        return to("/admin/sessions", "Сессия не найдена", "error")

    meters = await db.fetch(
        "SELECT * FROM meter_values WHERE session_id = $1 ORDER BY ts", session_id
    )
    transactions = await db.fetch(
        """
        SELECT * FROM wallet_transactions
         WHERE reference_type = 'session' AND reference_id = $1
         ORDER BY created_at
        """,
        session_id,
    )
    labels = [m["ts"].strftime("%H:%M") for m in meters]
    power = [(lab, float(m["power_kw"] or 0)) for lab, m in zip(labels, meters)]
    energy = [(lab, float(m["energy_kwh"] or 0)) for lab, m in zip(labels, meters)]

    return render(
        request,
        "session_detail.html",
        user=user,
        session=session,
        meters=meters,
        transactions=transactions,
        power_chart=line_chart(power, unit="кВт", color="#7c3aed") if len(power) > 1 else None,
        energy_chart=line_chart(energy, unit="кВт·ч", color="#059669") if len(energy) > 1 else None,
    )
