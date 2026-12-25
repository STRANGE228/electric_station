"""ЛК Администратора: зарядные станции, коннекторы, OCPP-команды, логи, показания."""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from decimal import Decimal

from fastapi import APIRouter, Depends, Request
from fastapi.responses import Response

from .. import db, forms
from ..security import User, admin_only, audit
from ..templating import render, to

router = APIRouter(prefix="/admin/stations", tags=["admin-stations"])

CONNECTOR_TYPES = ("TYPE1", "TYPE2", "CCS", "CHADEMO")
STATION_STATUSES = ("ONLINE", "OFFLINE", "MAINTENANCE")
OPERATION_MODES = ("PUBLIC", "RESERVED", "CLOSED")
PAYMENT_METHODS = ("CARD", "APPLE_PAY", "GOOGLE_PAY", "PAYPAL")
COMMANDS = {
    "reset": "Reset",
    "update-firmware": "UpdateFirmware",
    "remote-start": "RemoteStartTransaction",
    "remote-stop": "RemoteStopTransaction",
    "unlock": "UnlockConnector",
    "meter-request": "TriggerMessage",
}


# --------------------------------------------------------------------------- #
# Список станций
# --------------------------------------------------------------------------- #

@router.get("")
async def stations_list(
    request: Request,
    user: User = Depends(admin_only),
    status: str | None = None,
    partner: int | None = None,
    alarm: int | None = None,
    q: str | None = None,
) -> Response:
    stations = await db.fetch(
        """
        SELECT o.*
          FROM v_station_overview o
         WHERE ($1::text IS NULL OR o.status::text = $1)
           AND ($2::bigint IS NULL OR o.partner_id = $2)
           AND ($3::int IS NULL OR ($3 = 1 AND o.alarms_count > 0))
           AND ($4::text IS NULL OR o.name ILIKE '%%' || $4 || '%%'
                OR o.address ILIKE '%%' || $4 || '%%'
                OR o.ocpp_identity ILIKE '%%' || $4 || '%%')
         ORDER BY o.alarms_count DESC, o.name
        """,
        status,
        partner,
        alarm,
        q,
    )
    partners = await db.fetch(
        "SELECT id, COALESCE(full_name, email) AS name FROM users WHERE role = 'PARTNER' ORDER BY 2"
    )
    alarms = await db.fetch("SELECT station_id, severity, code, detail FROM v_station_alarms")
    alarm_map: dict[int, list] = {}
    for a in alarms:
        alarm_map.setdefault(a["station_id"], []).append(a)

    return render(
        request,
        "stations.html",
        user=user,
        stations=stations,
        partners=partners,
        alarm_map=alarm_map,
        filters={"status": status, "partner": partner, "alarm": alarm, "q": q},
        cabinet="admin",
        total=len(stations),
    )


# --------------------------------------------------------------------------- #
# Подключение новой станции
# --------------------------------------------------------------------------- #

@router.get("/new")
async def station_new(request: Request, user: User = Depends(admin_only)) -> Response:
    partners = await db.fetch(
        "SELECT id, COALESCE(full_name, email) AS name FROM users WHERE role = 'PARTNER' ORDER BY 2"
    )
    return render(
        request,
        "station_form.html",
        user=user,
        partners=partners,
        station=None,
        connector_types=CONNECTOR_TYPES,
        statuses=STATION_STATUSES,
        modes=OPERATION_MODES,
        payment_methods=PAYMENT_METHODS,
    )


@router.post("")
async def station_create(request: Request, user: User = Depends(admin_only)) -> Response:
    form = await request.form()
    try:
        name = forms.req(form, "name")
        ocpp_identity = forms.req(form, "ocpp_identity")
    except ValueError as exc:
        return to("/admin/stations/new", str(exc), "error")

    try:
        async with db.transaction() as conn:
            station_id = await conn.fetchval(
                """
                INSERT INTO stations (ocpp_identity, name, address, latitude, longitude, status,
                                      partner_id, operation_mode, payment_methods)
                VALUES ($1, $2, $3, $4, $5, $6::station_status, $7, $8, $9::text[])
                RETURNING id
                """,
                ocpp_identity,
                name,
                forms.get(form, "address"),
                forms.num(form, "latitude"),
                forms.num(form, "longitude"),
                forms.get(form, "status", "OFFLINE"),
                forms.integer(form, "partner_id"),
                forms.get(form, "operation_mode", "PUBLIC"),
                forms.list_(form, "payment_methods") or ["CARD"],
            )
            count = forms.integer(form, "connectors", 1) or 1
            ctype = forms.get(form, "connector_type", "TYPE2")
            power = forms.num(form, "power_kw", Decimal("22"))
            for number in range(1, min(count, 20) + 1):
                await conn.execute(
                    """
                    INSERT INTO connectors (station_id, connector_number, connector_type, power_kw, status)
                    VALUES ($1, $2, $3::connector_type, $4, 'AVAILABLE')
                    """,
                    station_id,
                    number,
                    ctype,
                    power,
                )
            await audit(
                user, "station.create", "stations", station_id, None,
                {"name": name, "ocpp_identity": ocpp_identity}, request, conn,
            )
    except Exception as exc:  # уникальность ocpp_identity и т.п.
        return to("/admin/stations/new", f"Не удалось создать станцию: {exc}", "error")

    return to(f"/admin/stations/{station_id}", "Станция подключена")


# --------------------------------------------------------------------------- #
# Карточка станции
# --------------------------------------------------------------------------- #

async def _station_or_none(station_id: int):
    return await db.fetchrow("SELECT * FROM v_station_overview WHERE id = $1", station_id)


@router.get("/{station_id}")
async def station_detail(request: Request, station_id: int, user: User = Depends(admin_only)) -> Response:
    station = await _station_or_none(station_id)
    if station is None:
        return to("/admin/stations", "Станция не найдена", "error")

    connectors = await db.fetch(
        """
        SELECT c.*, t.id AS tariff_id, t.name AS tariff_name,
               t.price_per_kwh, t.price_per_minute, t.start_fee
          FROM connectors c
          LEFT JOIN connector_tariffs ct ON ct.connector_id = c.id AND ct.is_active
          LEFT JOIN tariffs t ON t.id = ct.tariff_id
         WHERE c.station_id = $1
         ORDER BY c.connector_number
        """,
        station_id,
    )
    tariffs = await db.fetch(
        """
        SELECT id, name, price_per_kwh, price_per_minute, start_fee, currency
          FROM tariffs WHERE is_active ORDER BY name
        """
    )
    partners = await db.fetch(
        "SELECT id, COALESCE(full_name, email) AS name FROM users WHERE role = 'PARTNER' ORDER BY 2"
    )
    alarms = await db.fetch(
        "SELECT * FROM v_station_alarms WHERE station_id = $1 ORDER BY severity, detected_at DESC",
        station_id,
    )
    sessions = await db.fetch(
        "SELECT * FROM v_session_details WHERE station_id = $1 ORDER BY start_time DESC LIMIT 8",
        station_id,
    )
    messages = await db.fetch(
        """
        SELECT * FROM ocpp_messages
         WHERE station_id = $1 ORDER BY created_at DESC LIMIT 8
        """,
        station_id,
    )
    meters = await db.fetch(
        """
        SELECT DISTINCT ON (m.connector_id)
               m.*, c.connector_number, c.connector_type
          FROM meter_values m
          JOIN connectors c ON c.id = m.connector_id
         WHERE c.station_id = $1
         ORDER BY m.connector_id, m.ts DESC
        """,
        station_id,
    )

    return render(
        request,
        "station_detail.html",
        user=user,
        station=station,
        connectors=connectors,
        tariffs=tariffs,
        partners=partners,
        alarms=alarms,
        sessions=sessions,
        messages=messages,
        meters=meters,
        statuses=STATION_STATUSES,
        modes=OPERATION_MODES,
        payment_methods=PAYMENT_METHODS,
        connector_types=CONNECTOR_TYPES,
    )


@router.post("/{station_id}/update")
async def station_update(request: Request, station_id: int, user: User = Depends(admin_only)) -> Response:
    form = await request.form()
    old = await db.fetchrow("SELECT * FROM stations WHERE id = $1", station_id)
    if old is None:
        return to("/admin/stations", "Станция не найдена", "error")

    try:
        await db.execute(
            """
            UPDATE stations
               SET name = $2,
                   ocpp_identity = $3,
                   address = $4,
                   latitude = $5,
                   longitude = $6,
                   status = $7::station_status,
                   operation_mode = $8,
                   partner_id = $9,
                   payment_methods = $10::text[]
             WHERE id = $1
            """,
            station_id,
            forms.req(form, "name"),
            forms.req(form, "ocpp_identity"),
            forms.get(form, "address"),
            forms.num(form, "latitude"),
            forms.num(form, "longitude"),
            forms.get(form, "status", old["status"]),
            forms.get(form, "operation_mode", "PUBLIC"),
            forms.integer(form, "partner_id"),
            forms.list_(form, "payment_methods") or ["CARD"],
        )
    except Exception as exc:
        return to(f"/admin/stations/{station_id}", f"Не удалось сохранить: {exc}", "error")

    await audit(
        user, "station.update", "stations", station_id,
        {"status": str(old["status"]), "partner_id": old["partner_id"]},
        {"status": forms.get(form, "status"), "partner_id": forms.integer(form, "partner_id")},
        request,
    )
    return to(f"/admin/stations/{station_id}", "Изменения сохранены")


@router.post("/{station_id}/delete")
async def station_delete(request: Request, station_id: int, user: User = Depends(admin_only)) -> Response:
    name = await db.fetchval("SELECT name FROM stations WHERE id = $1", station_id)
    await db.execute("DELETE FROM stations WHERE id = $1", station_id)
    await audit(user, "station.delete", "stations", station_id, {"name": name}, None, request)
    return to("/admin/stations", f"Станция «{name}» удалена")


# --------------------------------------------------------------------------- #
# Коннекторы
# --------------------------------------------------------------------------- #

@router.post("/{station_id}/connectors")
async def connector_add(request: Request, station_id: int, user: User = Depends(admin_only)) -> Response:
    form = await request.form()
    number = forms.integer(form, "connector_number")
    if not number:
        max_no = await db.fetchval(
            "SELECT COALESCE(max(connector_number), 0) FROM connectors WHERE station_id = $1",
            station_id,
        )
        number = (max_no or 0) + 1
    try:
        await db.execute(
            """
            INSERT INTO connectors (station_id, connector_number, connector_type, power_kw, status)
            VALUES ($1, $2, $3::connector_type, $4, 'AVAILABLE')
            """,
            station_id,
            number,
            forms.get(form, "connector_type", "TYPE2"),
            forms.num(form, "power_kw", Decimal("22")),
        )
    except Exception as exc:
        return to(f"/admin/stations/{station_id}", f"Не удалось добавить коннектор: {exc}", "error")
    return to(f"/admin/stations/{station_id}", f"Коннектор №{number} добавлен")


@router.post("/{station_id}/connectors/{connector_id}/status")
async def connector_status(
    request: Request, station_id: int, connector_id: int, user: User = Depends(admin_only)
) -> Response:
    form = await request.form()
    status = forms.get(form, "status", "AVAILABLE")
    await db.execute(
        "UPDATE connectors SET status = $2::connector_status WHERE id = $1 AND station_id = $3",
        connector_id,
        status,
        station_id,
    )
    await audit(user, "connector.status", "connectors", connector_id, None, {"status": status}, request)
    return to(f"/admin/stations/{station_id}", f"Статус коннектора изменён на {status}")


@router.post("/{station_id}/connectors/{connector_id}/tariff")
async def connector_tariff(
    request: Request, station_id: int, connector_id: int, user: User = Depends(admin_only)
) -> Response:
    form = await request.form()
    tariff_id = forms.integer(form, "tariff_id")
    if not tariff_id:
        return to(f"/admin/stations/{station_id}", "Выберите тариф", "error")

    async with db.transaction() as conn:
        old = await conn.fetchval(
            "SELECT tariff_id FROM connector_tariffs WHERE connector_id = $1 AND is_active",
            connector_id,
        )
        await conn.execute(
            "UPDATE connector_tariffs SET is_active = false WHERE connector_id = $1 AND is_active",
            connector_id,
        )
        await conn.execute(
            "INSERT INTO connector_tariffs (connector_id, tariff_id) VALUES ($1, $2)",
            connector_id,
            tariff_id,
        )
        await audit(
            user, "connector.tariff", "connectors", connector_id,
            {"tariff_id": old}, {"tariff_id": tariff_id}, request, conn,
        )
    return to(f"/admin/stations/{station_id}", "Тариф назначен")


# --------------------------------------------------------------------------- #
# OCPP-команды
# --------------------------------------------------------------------------- #

@router.post("/{station_id}/command")
async def station_command(request: Request, station_id: int, user: User = Depends(admin_only)) -> Response:
    form = await request.form()
    command = forms.get(form, "command", "")
    action = COMMANDS.get(command)
    if action is None:
        return to(f"/admin/stations/{station_id}", "Неизвестная команда", "error")

    connector_id = forms.integer(form, "connector_id")
    connector_number = None
    transaction_id = None
    if connector_id:
        row = await db.fetchrow(
            "SELECT connector_number, current_session_id FROM connectors WHERE id = $1 AND station_id = $2",
            connector_id,
            station_id,
        )
        if row:
            connector_number = row["connector_number"]
            transaction_id = row["current_session_id"]

    payload: dict = {}
    if command == "reset":
        payload = {"type": "Soft"}
    elif command == "update-firmware":
        payload = {
            "location": forms.get(form, "location", "https://firmware.local/latest.bin"),
            "retrieveDate": datetime.now(timezone.utc).isoformat(),
        }
    elif command == "remote-start":
        payload = {"connectorId": connector_number or 1, "idTag": forms.get(form, "id_tag", "admin")}
    elif command == "remote-stop":
        payload = {"transactionId": transaction_id or 0}
    elif command == "unlock":
        payload = {"connectorId": connector_number or 1}
    elif command == "meter-request":
        payload = {"requestedMessage": "MeterValues", "connectorId": connector_number or 1}

    unique_id = str(uuid.uuid4())
    async with db.transaction() as conn:
        await conn.execute(
            """
            INSERT INTO ocpp_messages (station_id, direction, message_type, action, unique_id, payload)
            VALUES ($1, 'OUT', 'CALL', $2, $3, $4::jsonb)
            """,
            station_id,
            action,
            unique_id,
            payload,
        )
        await audit(
            user, f"ocpp.{command}", "stations", station_id,
            None, {"action": action, "unique_id": unique_id, "payload": payload}, request, conn,
        )

    label = {
        "reset": "Команда Reset отправлена",
        "update-firmware": "Команда UpdateFirmware отправлена",
        "remote-start": "Команда RemoteStartTransaction отправлена",
        "remote-stop": "Команда RemoteStopTransaction отправлена",
        "unlock": "Команда UnlockConnector отправлена",
        "meter-request": "Запрос показаний счётчика отправлен",
    }[command]
    return to(f"/admin/stations/{station_id}", label)


# --------------------------------------------------------------------------- #
# Логи OCPP
# --------------------------------------------------------------------------- #

@router.get("/{station_id}/logs")
async def station_logs(
    request: Request,
    station_id: int,
    user: User = Depends(admin_only),
    direction: str | None = None,
    action: str | None = None,
    limit: int = 100,
) -> Response:
    station = await db.fetchrow("SELECT id, name, ocpp_identity FROM stations WHERE id = $1", station_id)
    if station is None:
        return to("/admin/stations", "Станция не найдена", "error")

    messages = await db.fetch(
        """
        SELECT * FROM ocpp_messages
         WHERE station_id = $1
           AND ($2::text IS NULL OR direction::text = $2)
           AND ($3::text IS NULL OR action ILIKE '%%' || $3 || '%%')
         ORDER BY created_at DESC
         LIMIT $4
        """,
        station_id,
        direction,
        action,
        min(limit, 500),
    )
    actions = await db.fetch(
        "SELECT DISTINCT action FROM ocpp_messages WHERE station_id = $1 AND action IS NOT NULL ORDER BY 1",
        station_id,
    )
    return render(
        request,
        "station_logs.html",
        user=user,
        station=station,
        messages=messages,
        actions=[a["action"] for a in actions],
        filters={"direction": direction, "action": action, "limit": limit},
    )


# --------------------------------------------------------------------------- #
# Снятие показаний счётчика
# --------------------------------------------------------------------------- #

@router.get("/{station_id}/meters")
async def station_meters(
    request: Request, station_id: int, user: User = Depends(admin_only), connector: int | None = None
) -> Response:
    station = await db.fetchrow("SELECT id, name, ocpp_identity FROM stations WHERE id = $1", station_id)
    if station is None:
        return to("/admin/stations", "Станция не найдена", "error")

    connectors = await db.fetch(
        "SELECT id, connector_number, connector_type, status FROM connectors WHERE station_id = $1 ORDER BY connector_number",
        station_id,
    )
    latest = await db.fetch(
        """
        SELECT DISTINCT ON (m.connector_id)
               m.*, c.connector_number, c.connector_type
          FROM meter_values m
          JOIN connectors c ON c.id = m.connector_id
         WHERE c.station_id = $1
         ORDER BY m.connector_id, m.ts DESC
        """,
        station_id,
    )
    values = await db.fetch(
        """
        SELECT m.*, c.connector_number, s.id AS session_id
          FROM meter_values m
          JOIN connectors c ON c.id = m.connector_id
          JOIN charging_sessions s ON s.id = m.session_id
         WHERE c.station_id = $1
           AND ($2::bigint IS NULL OR c.id = $2)
         ORDER BY m.ts DESC
         LIMIT 200
        """,
        station_id,
        connector,
    )
    return render(
        request,
        "station_meters.html",
        user=user,
        station=station,
        connectors=connectors,
        latest=latest,
        values=values,
        connector=connector,
    )
