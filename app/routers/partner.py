"""ЛК Партнёра: дашборд, станции, сессии, сотрудники, клиенты.

Тарифы и финансовые разделы подключаются фабриками (_tariffs, _finance):
логика та же, что у администратора, но с областью видимости «только свой партнёр».
"""
from __future__ import annotations

import json
from datetime import date

from fastapi import APIRouter, Depends, Request
from fastapi.responses import Response

from .. import db, forms
from ..charts import bar_chart, line_chart
from ..security import User, current_user, hash_password, require_perm, audit, Forbidden
from ..templating import render, to

from . import _finance, _tariffs

router = APIRouter(prefix="/partner", tags=["partner"])

PERMISSION_KEYS = (
    ("dashboard", "Дашборд"),
    ("stations", "Станции"),
    ("sessions", "Сессии"),
    ("tariffs", "Тарифы"),
    ("payments", "Платежи"),
    ("reports", "Отчёты"),
    ("employees", "Сотрудники"),
    ("clients", "Клиенты"),
)
AUTH_METHODS = ("EMAIL", "GOOGLE", "APPLE", "TELEGRAM")


def _pid(user: User) -> int:
    """Идентификатор партнёра, к которому привязан пользователь.

    Администратор к партнёру не привязан: ему доступны те же данные в /admin,
    поэтому партнёрские разделы для него закрыты (403), а не падают с ошибкой.
    """
    pid = user.scope_partner_id
    if pid is None:
        raise Forbidden()
    return pid


async def _client_belongs(partner_id: int, client_id: int) -> bool:
    return bool(
        await db.fetchval(
            """
            SELECT EXISTS (
                SELECT 1 FROM charging_sessions cs
                  JOIN stations st ON st.id = cs.station_id
                 WHERE cs.user_id = $2 AND st.partner_id = $1
            ) OR EXISTS (
                SELECT 1 FROM users u WHERE u.id = $2 AND u.partner_id = $1
            )
            """,
            partner_id,
            client_id,
        )
    )


# --------------------------------------------------------------------------- #
# Дашборд
# --------------------------------------------------------------------------- #

@router.get("")
async def dashboard(request: Request, user: User = Depends(current_user)) -> Response:
    if user.is_admin:
        return to("/admin")
    if not user.can("dashboard"):
        for perm in ("stations", "sessions", "reports", "clients"):
            if user.can(perm):
                return to(f"/partner/{perm}")
    pid = _pid(user)

    kpi = await db.fetchrow(
        """
        SELECT
          (SELECT count(*) FROM stations WHERE partner_id = $1)                     AS stations_total,
          (SELECT count(*) FROM stations WHERE partner_id = $1 AND status = 'ONLINE') AS stations_online,
          (SELECT count(*) FROM v_station_alarms a
            JOIN stations s ON s.id = a.station_id WHERE s.partner_id = $1)         AS alarms,
          (SELECT count(*) FROM charging_sessions cs
            JOIN stations s ON s.id = cs.station_id
           WHERE s.partner_id = $1 AND cs.status = 'ACTIVE')                        AS active_sessions,
          (SELECT count(*) FROM charging_sessions cs
            JOIN stations s ON s.id = cs.station_id
           WHERE s.partner_id = $1 AND cs.status = 'COMPLETED')                     AS sessions_total,
          (SELECT COALESCE(sum(cs.total_cost), 0) FROM charging_sessions cs
            JOIN stations s ON s.id = cs.station_id
           WHERE s.partner_id = $1 AND cs.payment_status = 'PAID'
             AND cs.start_time > now() - interval '30 days')                        AS revenue_30d,
          (SELECT COALESCE(sum(cs.total_energy_kwh), 0) FROM charging_sessions cs
            JOIN stations s ON s.id = cs.station_id
           WHERE s.partner_id = $1 AND cs.start_time > now() - interval '30 days')  AS energy_30d,
          (SELECT count(*) FROM tariffs WHERE created_by = $1)                      AS tariffs_count,
          (SELECT count(DISTINCT cs.user_id) FROM charging_sessions cs
            JOIN stations s ON s.id = cs.station_id
           WHERE s.partner_id = $1)                                                 AS clients_count,
          (SELECT count(*) FROM users WHERE partner_id = $1)                        AS employees_count
        """,
        pid,
    )

    revenue = await db.fetch(
        """
        SELECT to_char(g.day, 'DD.MM') AS label, COALESCE(sum(cs.total_cost), 0) AS value
          FROM generate_series((current_date - 13)::timestamp, current_date::timestamp,
                               interval '1 day') AS g(day)
          LEFT JOIN stations st ON st.partner_id = $1
          LEFT JOIN charging_sessions cs
                 ON cs.station_id = st.id
                AND date_trunc('day', cs.start_time) = g.day
                AND cs.payment_status = 'PAID'
         GROUP BY g.day ORDER BY g.day
        """,
        pid,
    )
    stations = await db.fetch(
        """
        SELECT * FROM v_station_overview WHERE partner_id = $1
         ORDER BY alarms_count DESC, revenue_30d DESC
        """,
        pid,
    )
    sessions = await db.fetch(
        """
        SELECT cs.id, cs.start_time, cs.status, cs.payment_status, cs.total_cost, cs.total_energy_kwh,
               st.name AS station_name, c.connector_number, u.email
          FROM charging_sessions cs
          JOIN stations st  ON st.id = cs.station_id
          JOIN connectors c ON c.id = cs.connector_id
          JOIN users u      ON u.id = cs.user_id
         WHERE st.partner_id = $1
         ORDER BY cs.start_time DESC LIMIT 8
        """,
        pid,
    )
    alarms = await db.fetch(
        """
        SELECT a.*, s.name AS station_name
          FROM v_station_alarms a JOIN stations s ON s.id = a.station_id
         WHERE s.partner_id = $1
         ORDER BY (a.severity = 'critical') DESC LIMIT 5
        """,
        pid,
    )

    return render(
        request,
        "dashboard_partner.html",
        user=user,
        kpi=kpi,
        stations=stations,
        sessions=sessions,
        alarms=alarms,
        revenue_chart=line_chart([(r["label"], float(r["value"])) for r in revenue], unit="₽")
        if len(revenue) > 1 else None,
        stations_chart=bar_chart(
            [(s["name"][:12], float(s["revenue_30d"] or 0)) for s in reversed(stations[:6])],
            unit="₽ за 30 дней", money=True,
        ) if stations else None,
    )


# --------------------------------------------------------------------------- #
# Станции партнёра
# --------------------------------------------------------------------------- #

@router.get("/stations")
async def stations(request: Request, user: User = Depends(require_perm("stations"))) -> Response:
    pid = _pid(user)
    rows = await db.fetch(
        "SELECT * FROM v_station_overview WHERE partner_id = $1 ORDER BY alarms_count DESC, name",
        pid,
    )
    alarms = await db.fetch(
        """
        SELECT a.* FROM v_station_alarms a JOIN stations s ON s.id = a.station_id
         WHERE s.partner_id = $1
        """,
        pid,
    )
    alarm_map: dict[int, list] = {}
    for a in alarms:
        alarm_map.setdefault(a["station_id"], []).append(a)

    return render(
        request,
        "stations.html",
        user=user,
        stations=rows,
        partners=[],
        alarm_map=alarm_map,
        filters={"status": None, "partner": None, "alarm": None, "q": None},
        cabinet="partner",
        total=len(rows),
        show_map=True,
    )


@router.get("/stations/{station_id}")
async def station_detail(
    request: Request, station_id: int, user: User = Depends(require_perm("stations"))
) -> Response:
    pid = _pid(user)
    station = await db.fetchrow(
        "SELECT * FROM v_station_overview WHERE id = $1 AND partner_id = $2", station_id, pid
    )
    if station is None:
        return to("/partner/stations", "Станция не найдена", "error")

    connectors = await db.fetch(
        """
        SELECT c.*, t.id AS tariff_id, t.name AS tariff_name, t.price_per_kwh, t.price_per_minute
          FROM connectors c
          LEFT JOIN connector_tariffs ct ON ct.connector_id = c.id AND ct.is_active
          LEFT JOIN tariffs t ON t.id = ct.tariff_id
         WHERE c.station_id = $1 ORDER BY c.connector_number
        """,
        station_id,
    )
    tariffs = await db.fetch(
        "SELECT id, name, price_per_kwh, currency FROM tariffs WHERE is_active AND created_by = $1 ORDER BY name",
        pid,
    )
    sessions = await db.fetch(
        "SELECT * FROM v_session_details WHERE station_id = $1 ORDER BY start_time DESC LIMIT 8",
        station_id,
    )
    alarms = await db.fetch(
        "SELECT * FROM v_station_alarms WHERE station_id = $1", station_id
    )
    return render(
        request,
        "partner_station.html",
        user=user,
        station=station,
        connectors=connectors,
        tariffs=tariffs,
        sessions=sessions,
        alarms=alarms,
    )


@router.post("/stations/{station_id}/connectors/{connector_id}/tariff")
async def assign_tariff(
    request: Request, station_id: int, connector_id: int,
    user: User = Depends(require_perm("tariffs")),
) -> Response:
    pid = _pid(user)
    form = await request.form()
    tariff_id = forms.integer(form, "tariff_id")
    if not tariff_id:
        return to(f"/partner/stations/{station_id}", "Выберите тариф", "error")

    owns = await db.fetchval(
        "SELECT 1 FROM connectors c JOIN stations s ON s.id = c.station_id WHERE c.id = $1 AND s.partner_id = $2",
        connector_id, pid,
    )
    if not owns:
        return to("/partner/stations", "Коннектор не найден", "error")

    async with db.transaction() as conn:
        await conn.execute(
            "UPDATE connector_tariffs SET is_active = false WHERE connector_id = $1 AND is_active",
            connector_id,
        )
        await conn.execute(
            "INSERT INTO connector_tariffs (connector_id, tariff_id) VALUES ($1, $2)",
            connector_id, tariff_id,
        )
        await audit(user, "connector.tariff", "connectors", connector_id, None,
                    {"tariff_id": tariff_id}, request, conn)
    return to(f"/partner/stations/{station_id}", "Тариф назначен")


# --------------------------------------------------------------------------- #
# Сессии партнёра
# --------------------------------------------------------------------------- #

@router.get("/sessions")
async def sessions(
    request: Request,
    user: User = Depends(require_perm("sessions")),
    status: str | None = None,
) -> Response:
    pid = _pid(user)
    rows = await db.fetch(
        """
        SELECT cs.id, cs.start_time, cs.end_time, cs.status, cs.payment_status,
               cs.total_energy_kwh, cs.total_cost,
               st.id AS station_id, st.name AS station_name, st.address,
               c.connector_number, c.connector_type, c.power_kw,
               u.full_name AS user_name, u.email AS user_email,
               t.name AS tariff_name,
               round(EXTRACT(EPOCH FROM (COALESCE(cs.end_time, now()) - cs.start_time)) / 60.0, 1) AS minutes
          FROM charging_sessions cs
          JOIN stations st  ON st.id = cs.station_id
          JOIN connectors c ON c.id = cs.connector_id
          JOIN users u      ON u.id = cs.user_id
          LEFT JOIN tariffs t ON t.id = cs.tariff_id
         WHERE st.partner_id = $1
           AND ($2::text IS NULL OR cs.status::text = $2)
         ORDER BY cs.start_time DESC LIMIT 300
        """,
        pid, status or None,
    )
    energy = await db.fetch(
        """
        SELECT to_char(date_trunc('day', cs.start_time), 'DD.MM') AS label,
               COALESCE(sum(cs.total_energy_kwh), 0) AS value
          FROM charging_sessions cs JOIN stations st ON st.id = cs.station_id
         WHERE st.partner_id = $1
         GROUP BY 1, date_trunc('day', cs.start_time) ORDER BY date_trunc('day', cs.start_time)
        """,
        pid,
    )
    stations_list = await db.fetch(
        "SELECT id, name FROM stations WHERE partner_id = $1 ORDER BY name", pid
    )
    return render(
        request,
        "sessions.html",
        user=user,
        sessions=rows,
        stations=stations_list,
        statuses=("PENDING", "ACTIVE", "COMPLETED", "FAILED", "CANCELLED"),
        connector_types=("TYPE1", "TYPE2", "CCS", "CHADEMO"),
        filters={"station": None, "status": status, "ctype": None, "min_power": None,
                 "date_from": None, "date_to": None, "q": None},
        energy_chart=line_chart([(r["label"], float(r["value"])) for r in energy], unit="кВт·ч")
        if len(energy) > 1 else None,
        revenue_chart=None,
        cabinet="partner",
        active_only=False,
        total_energy=sum(float(r["value"]) for r in energy),
        total_revenue=sum(float(r["total_cost"] or 0) for r in rows),
    )


@router.get("/sessions/{session_id}")
async def session_detail(
    request: Request, session_id: int, user: User = Depends(require_perm("sessions"))
) -> Response:
    pid = _pid(user)
    session = await db.fetchrow(
        """
        SELECT d.* FROM v_session_details d
          JOIN stations s ON s.id = d.station_id
         WHERE d.id = $1 AND s.partner_id = $2
        """,
        session_id, pid,
    )
    if session is None:
        return to("/partner/sessions", "Сессия не найдена", "error")
    meters = await db.fetch(
        "SELECT * FROM meter_values WHERE session_id = $1 ORDER BY ts", session_id
    )
    labels = [m["ts"].strftime("%H:%M") for m in meters]
    power = [(lab, float(m["power_kw"] or 0)) for lab, m in zip(labels, meters)]
    return render(
        request,
        "session_detail.html",
        user=user,
        session=session,
        meters=meters,
        transactions=[],
        power_chart=line_chart(power, unit="кВт", color="#7c3aed") if len(power) > 1 else None,
        energy_chart=None,
    )


# --------------------------------------------------------------------------- #
# Сотрудники
# --------------------------------------------------------------------------- #

@router.get("/employees")
async def employees(request: Request, user: User = Depends(require_perm("employees"))) -> Response:
    pid = _pid(user)
    rows = await db.fetch(
        "SELECT * FROM users WHERE partner_id = $1 ORDER BY full_name", pid
    )
    return render(
        request, "employees.html", user=user, employees=rows,
        permission_keys=PERMISSION_KEYS, owner=user,
    )


@router.post("/employees")
async def employee_create(request: Request, user: User = Depends(require_perm("employees"))) -> Response:
    pid = _pid(user)
    form = await request.form()
    try:
        email = forms.req(form, "email").lower()
        password = forms.req(form, "password")
    except ValueError as exc:
        return to("/partner/employees", str(exc), "error")
    if len(password) < 8:
        return to("/partner/employees", "Пароль должен быть не короче 8 символов", "error")
    perms = {key: forms.boolean(form, key) for key, _ in PERMISSION_KEYS}
    try:
        employee_id = await db.fetchval(
            """
            INSERT INTO users (email, password_hash, full_name, phone, role, status, partner_id, permissions)
            VALUES ($1, $2, $3, $4, 'CLIENT', 'ACTIVE', $5, $6::jsonb)
            RETURNING id
            """,
            email,
            hash_password(password),
            forms.get(form, "full_name"),
            forms.get(form, "phone"),
            pid,
            perms,
        )
    except Exception as exc:
        return to("/partner/employees", f"Не удалось добавить сотрудника: {exc}", "error")
    await audit(user, "employee.create", "users", employee_id, None, {"email": email}, request)
    return to("/partner/employees", "Сотрудник добавлен")


@router.post("/employees/{employee_id}/permissions")
async def employee_permissions(
    request: Request, employee_id: int, user: User = Depends(require_perm("employees"))
) -> Response:
    pid = _pid(user)
    form = await request.form()
    perms = {key: forms.boolean(form, key) for key, _ in PERMISSION_KEYS}
    await db.execute(
        "UPDATE users SET permissions = $3::jsonb WHERE id = $1 AND partner_id = $2",
        employee_id, pid, perms,
    )
    await audit(user, "employee.permissions", "users", employee_id, None, perms, request)
    return to("/partner/employees", "Права сотрудника обновлены")


@router.post("/employees/{employee_id}/status")
async def employee_status(
    request: Request, employee_id: int, user: User = Depends(require_perm("employees"))
) -> Response:
    pid = _pid(user)
    form = await request.form()
    status = forms.get(form, "status", "ACTIVE")
    await db.execute(
        "UPDATE users SET status = $3::user_status WHERE id = $1 AND partner_id = $2",
        employee_id, pid, status,
    )
    return to("/partner/employees", f"Статус сотрудника: {status}")


@router.post("/employees/{employee_id}/password")
async def employee_password(
    request: Request, employee_id: int, user: User = Depends(require_perm("employees"))
) -> Response:
    pid = _pid(user)
    form = await request.form()
    password = forms.get(form, "password") or ""
    if len(password) < 8:
        return to("/partner/employees", "Пароль слишком короткий", "error")
    await db.execute(
        "UPDATE users SET password_hash = $3 WHERE id = $1 AND partner_id = $2",
        employee_id, pid, hash_password(password),
    )
    await audit(user, "employee.password", "users", employee_id, None, None, request)
    return to("/partner/employees", "Пароль сотрудника обновлён")


# --------------------------------------------------------------------------- #
# Клиенты партнёра
# --------------------------------------------------------------------------- #

@router.get("/clients")
async def clients(
    request: Request,
    user: User = Depends(require_perm("clients")),
    status: str | None = None,
    q: str | None = None,
) -> Response:
    pid = _pid(user)
    rows = await db.fetch(
        """
        SELECT u.id, u.email, u.full_name, u.phone, u.status, u.region, u.auth_methods, u.created_at,
               w.balance, w.currency,
               st.name AS last_station,
               count(cs.id) AS sessions_count,
               COALESCE(sum(cs.total_cost) FILTER (WHERE cs.payment_status = 'PAID'), 0) AS spent_total,
               max(cs.start_time) AS last_session_at
          FROM users u
          LEFT JOIN wallets w ON w.user_id = u.id
          LEFT JOIN charging_sessions cs ON cs.user_id = u.id
          LEFT JOIN stations st ON st.id = cs.station_id AND st.partner_id = $1
         WHERE u.role = 'CLIENT' AND u.partner_id IS NULL
           AND EXISTS (
                 SELECT 1 FROM charging_sessions cs2
                   JOIN stations s2 ON s2.id = cs2.station_id
                  WHERE cs2.user_id = u.id AND s2.partner_id = $1)
           AND ($2::text IS NULL OR u.status::text = $2)
           AND ($3::text IS NULL OR u.email ILIKE '%%' || $3 || '%%'
                OR u.full_name ILIKE '%%' || $3 || '%%')
         GROUP BY u.id, w.balance, w.currency, st.name
         ORDER BY max(cs.start_time) DESC NULLS LAST
        """,
        pid, status or None, q or None,
    )
    # «Партнёр» для клиента партнёра — сам партнёр
    clients_rows = [dict(r, last_partner=user.display_name) for r in rows]
    return render(
        request,
        "users.html",
        user=user,
        users=clients_rows,
        regions=[],
        filters={"status": status, "region": None, "q": q},
        cabinet="partner",
        list_path="/partner/clients",
        xlsx_url="/exports/partner_clients.xlsx",
        csv_url=None,
    )


@router.post("/clients")
async def client_create(request: Request, user: User = Depends(require_perm("clients"))) -> Response:
    form = await request.form()
    try:
        email = forms.req(form, "email").lower()
        password = forms.req(form, "password")
    except ValueError as exc:
        return to("/partner/clients", str(exc), "error")
    if len(password) < 8:
        return to("/partner/clients", "Пароль должен быть не короче 8 символов", "error")
    async with db.transaction() as conn:
        client_id = await conn.fetchval(
            """
            INSERT INTO users (email, password_hash, full_name, phone, role, status, region)
            VALUES ($1, $2, $3, $4, 'CLIENT', 'ACTIVE', $5)
            RETURNING id
            """,
            email, hash_password(password),
            forms.get(form, "full_name"), forms.get(form, "phone"), forms.get(form, "region"),
        )
        await conn.execute("INSERT INTO wallets (user_id) VALUES ($1)", client_id)
        await audit(user, "client.create", "users", client_id, None, {"email": email}, request, conn)
    return to("/partner/clients", "Клиент добавлен")


@router.get("/clients/{client_id}")
async def client_detail(
    request: Request, client_id: int, user: User = Depends(require_perm("clients"))
) -> Response:
    pid = _pid(user)
    if not await _client_belongs(pid, client_id):
        return to("/partner/clients", "Клиент не найден", "error")
    client = await db.fetchrow(
        """
        SELECT u.*, w.balance, w.currency FROM users u
          LEFT JOIN wallets w ON w.user_id = u.id WHERE u.id = $1
        """,
        client_id,
    )
    sessions = await db.fetch(
        "SELECT * FROM v_session_details WHERE user_id = $1 ORDER BY start_time DESC LIMIT 10",
        client_id,
    )
    transactions = await db.fetch(
        """
        SELECT t.* FROM wallet_transactions t JOIN wallets w ON w.id = t.wallet_id
         WHERE w.user_id = $1 ORDER BY t.created_at DESC LIMIT 10
        """,
        client_id,
    )
    return render(
        request, "user_detail.html", user=user, client=client,
        sessions=sessions, transactions=transactions,
        auth_methods=AUTH_METHODS, cabinet="partner",
        list_path="/partner/clients",
        api_path=f"/partner/clients/{client_id}",
    )


@router.post("/clients/{client_id}/update")
async def client_update(
    request: Request, client_id: int, user: User = Depends(require_perm("clients"))
) -> Response:
    pid = _pid(user)
    if not await _client_belongs(pid, client_id):
        return to("/partner/clients", "Клиент не найден", "error")
    form = await request.form()
    password = forms.get(form, "new_password")
    if password and len(password) < 8:
        return to(f"/partner/clients/{client_id}", "Пароль слишком короткий", "error")
    await db.execute(
        """
        UPDATE users SET full_name = $2, email = $3, phone = $4, region = $5, status = $6::user_status
         WHERE id = $1 AND partner_id IS NULL
        """,
        client_id,
        forms.get(form, "full_name"),
        forms.req(form, "email").lower(),
        forms.get(form, "phone"),
        forms.get(form, "region"),
        forms.get(form, "status", "ACTIVE"),
    )
    if password:
        await db.execute(
            "UPDATE users SET password_hash = $2 WHERE id = $1", client_id, hash_password(password)
        )
    await audit(user, "client.update", "users", client_id, None, {"email": forms.get(form, "email")}, request)
    return to(f"/partner/clients/{client_id}", "Данные клиента сохранены")


@router.post("/clients/{client_id}/auth-methods")
async def client_auth_methods(
    request: Request, client_id: int, user: User = Depends(require_perm("clients"))
) -> Response:
    pid = _pid(user)
    if not await _client_belongs(pid, client_id):
        return to("/partner/clients", "Клиент не найден", "error")
    form = await request.form()
    action = forms.get(form, "action", "add")
    method = forms.get(form, "method", "EMAIL")
    if action == "remove":
        await db.execute(
            "UPDATE users SET auth_methods = array_remove(auth_methods, $2) WHERE id = $1",
            client_id, method,
        )
        return to(f"/partner/clients/{client_id}", f"Способ {method} отвязан")
    await db.execute(
        """
        UPDATE users SET auth_methods = (SELECT array_agg(DISTINCT x) FROM unnest(auth_methods || $2::text) AS x)
         WHERE id = $1
        """,
        client_id, method,
    )
    return to(f"/partner/clients/{client_id}", f"Способ {method} привязан")


# --------------------------------------------------------------------------- #
# Подключение фабрик: тарифы и финансовые разделы
# --------------------------------------------------------------------------- #

router.include_router(
    _tariffs.build(
        prefix="/tariffs",
        cabinet="partner",
        guard=require_perm("tariffs"),
        scope=lambda user: user.scope_partner_id,
        title="Тарифы партнёра",
    )
)

router.include_router(
    _finance.build(
        prefix="",
        cabinet="partner",
        scope=lambda user: user.scope_partner_id,
        guards={"payments": require_perm("payments"), "reports": require_perm("reports")},
    )
)
