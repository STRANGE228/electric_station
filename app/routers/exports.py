"""Выгрузки XLSX/CSV для ЛК (платежи, отчёты, клиенты, сессии)."""
from __future__ import annotations

import csv
import io
from datetime import date, timedelta

from fastapi import APIRouter, Depends, Request
from fastapi.responses import Response, StreamingResponse
from openpyxl import Workbook
from openpyxl.styles import Alignment, Font, PatternFill
from openpyxl.utils import get_column_letter

from .. import db
from ..security import User, current_user, Forbidden
from ._finance import REPORT_KINDS

router = APIRouter(prefix="/exports", tags=["exports"])

XLSX_MIME = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
HEADER_FILL = PatternFill("solid", fgColor="1E3A8A")
HEADER_FONT = Font(color="FFFFFF", bold=True, size=10)


def _partner(user: User) -> int | None:
    if user.is_admin:
        return None
    pid = user.scope_partner_id
    if pid is None:
        raise Forbidden()
    return pid


def _sheet(ws, title: str, headers: list[str], rows: list[list], widths: list[int] | None = None,
           number_formats: dict[int, str] | None = None) -> None:
    ws.title = title[:31]
    ws.append(headers)
    for cell in ws[1]:
        cell.fill = HEADER_FILL
        cell.font = HEADER_FONT
        cell.alignment = Alignment(vertical="center", wrap_text=True)
    for row in rows:
        ws.append(row)
    ws.freeze_panes = "A2"
    ws.auto_filter.ref = ws.dimensions
    for idx, width in enumerate(widths or [], start=1):
        ws.column_dimensions[get_column_letter(idx)].width = width
    for column, fmt in (number_formats or {}).items():
        for cell in ws[get_column_letter(column)][1:]:
            cell.number_format = fmt


def _xlsx(wb: Workbook, filename: str) -> StreamingResponse:
    buffer = io.BytesIO()
    wb.save(buffer)
    buffer.seek(0)
    return StreamingResponse(
        buffer,
        media_type=XLSX_MIME,
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )


@router.get("/payments.xlsx")
async def payments_xlsx(request: Request, user: User = Depends(current_user)) -> Response:
    partner = _partner(user)
    rows = await db.fetch(
        """
        SELECT p.created_at, u.email, u.full_name, p.method, p.status, p.amount, p.currency,
               p.external_id
          FROM payments p JOIN users u ON u.id = p.user_id
         WHERE ($1::bigint IS NULL OR EXISTS (
                 SELECT 1 FROM charging_sessions cs JOIN stations st ON st.id = cs.station_id
                  WHERE cs.user_id = p.user_id AND st.partner_id = $1))
         ORDER BY p.created_at DESC
        """,
        partner,
    )
    wb = Workbook()
    _sheet(
        wb.active,
        "Платежи",
        ["Дата", "E-mail", "Клиент", "Способ", "Статус", "Сумма", "Валюта", "Внешний ID"],
        [[r["created_at"].replace(tzinfo=None), r["email"], r["full_name"], r["method"],
          r["status"], float(r["amount"]), r["currency"], r["external_id"]] for r in rows],
        widths=[20, 28, 24, 14, 12, 12, 8, 22],
        number_formats={1: "DD.MM.YYYY HH:MM", 6: "#,##0.00"},
    )
    invoices = await db.fetch(
        """
        SELECT cs.start_time, cs.id, st.name, c.connector_number, u.email,
               cs.total_energy_kwh, cs.total_cost, cs.payment_status, cs.status
          FROM charging_sessions cs
          JOIN stations st ON st.id = cs.station_id
          JOIN connectors c ON c.id = cs.connector_id
          JOIN users u ON u.id = cs.user_id
         WHERE cs.total_cost IS NOT NULL
           AND ($1::bigint IS NULL OR st.partner_id = $1)
         ORDER BY cs.start_time DESC
        """,
        partner,
    )
    _sheet(
        wb.create_sheet(),
        "Счета за сессии",
        ["Начало", "№ сессии", "Станция", "Коннектор", "Клиент", "кВт·ч", "Сумма", "Оплата", "Статус сессии"],
        [[r["start_time"].replace(tzinfo=None), r["id"], r["name"], r["connector_number"], r["email"],
          float(r["total_energy_kwh"] or 0), float(r["total_cost"]), r["payment_status"], r["status"]]
         for r in invoices],
        widths=[20, 10, 26, 11, 28, 10, 12, 11, 13],
        number_formats={1: "DD.MM.YYYY HH:MM", 6: "#,##0.000", 7: "#,##0.00"},
    )
    return _xlsx(wb, "payments.xlsx")


@router.get("/sessions.xlsx")
async def sessions_xlsx(request: Request, user: User = Depends(current_user)) -> Response:
    partner = _partner(user)
    rows = await db.fetch(
        """
        SELECT cs.id, cs.start_time, cs.end_time, st.name AS station, st.address,
               c.connector_number, c.connector_type, c.power_kw, u.email,
               cs.total_energy_kwh, cs.total_cost, cs.status, cs.payment_status, cs.stop_reason
          FROM charging_sessions cs
          JOIN stations st ON st.id = cs.station_id
          JOIN connectors c ON c.id = cs.connector_id
          JOIN users u ON u.id = cs.user_id
         WHERE ($1::bigint IS NULL OR st.partner_id = $1)
         ORDER BY cs.start_time DESC
        """,
        partner,
    )
    wb = Workbook()
    _sheet(
        wb.active,
        "Сессии",
        ["№", "Начало", "Окончание", "Станция", "Адрес", "Коннектор", "Тип", "кВт", "Клиент",
         "кВт·ч", "Стоимость", "Статус", "Оплата", "Причина остановки"],
        [[r["id"], r["start_time"].replace(tzinfo=None),
          r["end_time"].replace(tzinfo=None) if r["end_time"] else None,
          r["station"], r["address"], r["connector_number"], r["connector_type"],
          float(r["power_kw"] or 0), r["email"], float(r["total_energy_kwh"] or 0),
          float(r["total_cost"] or 0), r["status"], r["payment_status"], r["stop_reason"]]
         for r in rows],
        widths=[7, 18, 18, 24, 30, 11, 9, 8, 26, 10, 12, 12, 11, 18],
        number_formats={2: "DD.MM.YYYY HH:MM", 3: "DD.MM.YYYY HH:MM", 10: "#,##0.000", 11: "#,##0.00"},
    )
    return _xlsx(wb, "sessions.xlsx")


@router.get("/users.xlsx")
@router.get("/partner_clients.xlsx")
async def clients_xlsx(request: Request, user: User = Depends(current_user)) -> Response:
    partner = _partner(user)
    rows = await db.fetch(
        """
        SELECT u.id, u.email, u.full_name, u.phone, u.region, u.status, u.created_at,
               u.auth_methods, w.balance, w.currency,
               (SELECT count(*) FROM charging_sessions cs WHERE cs.user_id = u.id) AS sessions,
               COALESCE((SELECT sum(cs.total_cost) FROM charging_sessions cs
                          WHERE cs.user_id = u.id AND cs.payment_status = 'PAID'), 0) AS spent
          FROM users u LEFT JOIN wallets w ON w.user_id = u.id
         WHERE u.role = 'CLIENT' AND u.partner_id IS NULL
           AND ($1::bigint IS NULL OR EXISTS (
                 SELECT 1 FROM charging_sessions cs JOIN stations st ON st.id = cs.station_id
                  WHERE cs.user_id = u.id AND st.partner_id = $1))
         ORDER BY u.created_at DESC
        """,
        partner,
    )
    wb = Workbook()
    _sheet(
        wb.active,
        "Клиенты",
        ["ID", "E-mail", "ФИО", "Телефон", "Регион", "Статус", "Регистрация",
         "Способы входа", "Баланс", "Валюта", "Сессий", "Потрачено"],
        [[r["id"], r["email"], r["full_name"], r["phone"], r["region"], r["status"],
          r["created_at"].replace(tzinfo=None), ", ".join(r["auth_methods"] or []),
          float(r["balance"] or 0), r["currency"], r["sessions"], float(r["spent"])] for r in rows],
        widths=[6, 30, 26, 16, 18, 11, 18, 20, 12, 8, 8, 12],
        number_formats={7: "DD.MM.YYYY", 9: "#,##0.00", 12: "#,##0.00"},
    )
    return _xlsx(wb, "clients.xlsx")


@router.get("/users.csv")
async def clients_csv(request: Request, user: User = Depends(current_user)) -> Response:
    """Список подписчиков для сервисов рассылок (SendPulse, MailChimp и т.п.)."""
    partner = _partner(user)
    rows = await db.fetch(
        """
        SELECT u.email, u.full_name, u.status, u.region
          FROM users u
         WHERE u.role = 'CLIENT' AND u.partner_id IS NULL AND u.status = 'ACTIVE'
           AND ($1::bigint IS NULL OR EXISTS (
                 SELECT 1 FROM charging_sessions cs JOIN stations st ON st.id = cs.station_id
                  WHERE cs.user_id = u.id AND st.partner_id = $1))
         ORDER BY u.email
        """,
        partner,
    )
    buffer = io.StringIO()
    writer = csv.writer(buffer, delimiter=";")
    writer.writerow(["email", "name", "region", "status"])
    for r in rows:
        writer.writerow([r["email"], r["full_name"] or "", r["region"] or "", r["status"]])
    data = buffer.getvalue().encode("utf-8-sig")
    return Response(
        data,
        media_type="text/csv; charset=utf-8",
        headers={"Content-Disposition": 'attachment; filename="mailing-list.csv"'},
    )


@router.get("/report.xlsx")
async def report_xlsx(
    request: Request,
    user: User = Depends(current_user),
    kind: str = "energy",
    date_from: str | None = None,
    date_to: str | None = None,
) -> Response:
    if kind not in REPORT_KINDS:
        kind = "energy"
    partner = _partner(user)
    today = date.today()
    d1 = date.fromisoformat(date_from) if date_from else today - timedelta(days=30)
    d2 = date.fromisoformat(date_to) if date_to else today

    daily = await db.fetch(
        """
        SELECT d.day, sum(d.sessions_count) AS sessions, sum(d.energy_kwh) AS energy,
               sum(d.revenue) AS revenue
          FROM v_energy_daily d JOIN stations s ON s.id = d.station_id
         WHERE d.day BETWEEN $1 AND $2 AND ($3::bigint IS NULL OR s.partner_id = $3)
         GROUP BY d.day ORDER BY d.day
        """,
        d1, d2, partner,
    )
    by_station = await db.fetch(
        """
        SELECT s.name, sum(d.sessions_count) AS sessions, sum(d.energy_kwh) AS energy,
               sum(d.revenue) AS revenue
          FROM v_energy_daily d JOIN stations s ON s.id = d.station_id
         WHERE d.day BETWEEN $1 AND $2 AND ($3::bigint IS NULL OR s.partner_id = $3)
         GROUP BY s.name ORDER BY s.name
        """,
        d1, d2, partner,
    )
    sessions = await db.fetch(
        """
        SELECT cs.id, cs.start_time, st.name, c.connector_number, u.email,
               cs.total_energy_kwh, cs.total_cost, cs.payment_status
          FROM charging_sessions cs
          JOIN stations st ON st.id = cs.station_id
          JOIN connectors c ON c.id = cs.connector_id
          JOIN users u ON u.id = cs.user_id
         WHERE cs.start_time >= $1::date AND cs.start_time < ($2::date + 1)
           AND ($3::bigint IS NULL OR st.partner_id = $3)
         ORDER BY cs.start_time DESC
        """,
        d1, d2, partner,
    )

    wb = Workbook()
    ws = wb.active
    _sheet(
        ws,
        "Сводка",
        ["Показатель", "Значение"],
        [
            ["Отчёт", REPORT_KINDS[kind]],
            ["Период", f"{d1.strftime('%d.%m.%Y')} — {d2.strftime('%d.%m.%Y')}"],
            ["Сессий", sum(int(r["sessions"] or 0) for r in daily)],
            ["Электроэнергия, кВт·ч", round(sum(float(r["energy"] or 0) for r in daily), 3)],
            ["Прибыль, ₽", round(sum(float(r["revenue"] or 0) for r in daily), 2)],
        ],
        widths=[32, 40],
        number_formats={2: "#,##0.00"},
    )
    _sheet(
        wb.create_sheet(),
        "По дням",
        ["Дата", "Сессий", "кВт·ч", "Прибыль, ₽"],
        [[r["day"], r["sessions"], float(r["energy"] or 0), float(r["revenue"] or 0)] for r in daily],
        widths=[14, 10, 14, 14],
        number_formats={1: "DD.MM.YYYY", 3: "#,##0.000", 4: "#,##0.00"},
    )
    _sheet(
        wb.create_sheet(),
        "По станциям",
        ["Станция", "Сессий", "кВт·ч", "Прибыль, ₽"],
        [[r["name"], r["sessions"], float(r["energy"] or 0), float(r["revenue"] or 0)] for r in by_station],
        widths=[30, 10, 14, 14],
        number_formats={3: "#,##0.000", 4: "#,##0.00"},
    )
    _sheet(
        wb.create_sheet(),
        "Список зарядок",
        ["№", "Начало", "Станция", "Коннектор", "Клиент", "кВт·ч", "Стоимость", "Оплата"],
        [[r["id"], r["start_time"].replace(tzinfo=None), r["name"], r["connector_number"], r["email"],
          float(r["total_energy_kwh"] or 0), float(r["total_cost"] or 0), r["payment_status"]]
         for r in sessions],
        widths=[8, 18, 26, 11, 28, 10, 12, 11],
        number_formats={2: "DD.MM.YYYY HH:MM", 6: "#,##0.000", 7: "#,##0.00"},
    )
    return _xlsx(wb, f"report-{kind}-{d1}-{d2}.xlsx")
