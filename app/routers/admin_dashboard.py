"""ЛК Администратора: дашборд с виджетами."""
from __future__ import annotations

from fastapi import APIRouter, Depends, Request
from fastapi.responses import Response

from .. import db
from ..charts import bar_chart, line_chart
from ..security import User, admin_only
from ..templating import render

router = APIRouter(prefix="/admin", tags=["admin"])


async def _kpi_row() -> dict:
    row = await db.fetchrow(
        """
        SELECT
          (SELECT count(*) FROM stations)                                             AS stations_total,
          (SELECT count(*) FROM stations WHERE status = 'ONLINE')                     AS stations_online,
          (SELECT count(*) FROM v_station_alarms)                                     AS alarms,
          (SELECT count(*) FROM charging_sessions WHERE status = 'ACTIVE')            AS active_sessions,
          (SELECT count(*) FROM users WHERE role = 'CLIENT' AND status = 'ACTIVE')    AS clients,
          (SELECT count(*) FROM users WHERE role = 'PARTNER')                         AS partners,
          (SELECT COALESCE(sum(balance), 0) FROM wallets)                             AS wallets_balance,
          (SELECT COALESCE(sum(total_cost), 0) FROM charging_sessions
            WHERE status = 'COMPLETED' AND payment_status = 'PAID'
              AND start_time > now() - interval '30 days')                            AS revenue_30d,
          (SELECT COALESCE(sum(total_energy_kwh), 0) FROM charging_sessions
            WHERE start_time > now() - interval '30 days')                            AS energy_30d,
          (SELECT count(*) FROM ocpp_messages WHERE created_at > now() - interval '24 hours') AS ocpp_24h
        """
    )
    return dict(row)


async def _revenue_series(days: int = 14, partner_id: int | None = None) -> list[tuple[str, float]]:
    rows = await db.fetch(
        """
        SELECT to_char(g.day, 'DD.MM') AS label,
               COALESCE(sum(cs.total_cost), 0) AS value
          FROM generate_series((current_date - ($1::int - 1))::timestamp,
                               current_date::timestamp, interval '1 day') AS g(day)
          LEFT JOIN stations st ON ($2::bigint IS NULL OR st.partner_id = $2)
          LEFT JOIN charging_sessions cs
                 ON cs.station_id = st.id
                AND date_trunc('day', cs.start_time) = g.day
                AND cs.status = 'COMPLETED'
                AND cs.payment_status = 'PAID'
         GROUP BY g.day
         ORDER BY g.day
        """,
        days,
        partner_id,
    )
    return [(r["label"], float(r["value"])) for r in rows]


@router.get("")
async def dashboard(request: Request, user: User = Depends(admin_only)) -> Response:
    kpi = await _kpi_row()
    revenue = await _revenue_series(14)

    alarms = await db.fetch(
        """
        SELECT a.*, s.name AS station_name
          FROM v_station_alarms a
          JOIN stations s ON s.id = a.station_id
         ORDER BY (a.severity = 'critical') DESC, a.detected_at DESC NULLS LAST
         LIMIT 6
        """
    )
    active = await db.fetch(
        """
        SELECT * FROM v_active_sessions
         ORDER BY start_time DESC LIMIT 6
        """
    )
    recent_payments = await db.fetch(
        """
        SELECT p.*, u.email
          FROM payments p JOIN users u ON u.id = p.user_id
         ORDER BY p.created_at DESC LIMIT 6
        """
    )
    top_stations = await db.fetch(
        """
        SELECT name, revenue_30d, energy_30d, alarms_count
          FROM v_station_overview
         ORDER BY revenue_30d DESC LIMIT 5
        """
    )

    return render(
        request,
        "dashboard_admin.html",
        user=user,
        kpi=kpi,
        alarms=alarms,
        active=active,
        payments=recent_payments,
        top_stations=top_stations,
        revenue_chart=line_chart(revenue, unit="выручка, ₽"),
        revenue_bars=bar_chart(
            [(r["name"][:14], float(r["revenue_30d"])) for r in reversed(top_stations)],
            color="#2563eb",
            unit="₽ за 30 дней",
            money=True,
        ),
    )
