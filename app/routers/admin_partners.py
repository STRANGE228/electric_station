"""ЛК Администратора: партнёры, их договоры, сотрудники и станции."""
from __future__ import annotations

from datetime import date
from decimal import Decimal

from fastapi import APIRouter, Depends, Request
from fastapi.responses import Response

from .. import db, forms
from ..charts import line_chart
from ..security import User, admin_only, audit, hash_password
from ..templating import render, to

router = APIRouter(prefix="/admin/partners", tags=["admin-partners"])

CONTRACT_STATUSES = ("DRAFT", "ACTIVE", "EXPIRED", "TERMINATED")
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


@router.get("")
async def partners_list(
    request: Request,
    user: User = Depends(admin_only),
    status: str | None = None,
    q: str | None = None,
) -> Response:
    partners = await db.fetch(
        """
        SELECT u.id, u.email, u.full_name, u.phone, u.status, u.created_at,
               (SELECT count(*) FROM stations s WHERE s.partner_id = u.id) AS stations_count,
               (SELECT count(*) FROM users e WHERE e.partner_id = u.id) AS employees_count,
               COALESCE((SELECT sum(cs.total_cost)
                           FROM charging_sessions cs
                           JOIN stations s ON s.id = cs.station_id
                          WHERE s.partner_id = u.id AND cs.payment_status = 'PAID'
                            AND cs.start_time > now() - interval '30 days'), 0) AS revenue_30d,
               (SELECT pc.status FROM partner_contracts pc
                 WHERE pc.partner_id = u.id
                 ORDER BY pc.signed_at DESC NULLS LAST LIMIT 1) AS contract_status,
               (SELECT pc.number FROM partner_contracts pc
                 WHERE pc.partner_id = u.id
                 ORDER BY pc.signed_at DESC NULLS LAST LIMIT 1) AS contract_number
          FROM users u
         WHERE u.role = 'PARTNER'
           AND ($1::text IS NULL OR u.status::text = $1)
           AND ($2::text IS NULL OR u.email ILIKE '%%' || $2 || '%%'
                OR u.full_name ILIKE '%%' || $2 || '%%')
         ORDER BY u.full_name
        """,
        status,
        q,
    )
    return render(
        request, "partners.html", user=user, partners=partners,
        filters={"status": status, "q": q},
    )


@router.get("/new")
async def partner_new(request: Request, user: User = Depends(admin_only)) -> Response:
    return render(
        request, "partner_form.html", user=user, partner=None,
        contract_statuses=CONTRACT_STATUSES,
    )


@router.post("")
async def partner_create(request: Request, user: User = Depends(admin_only)) -> Response:
    form = await request.form()
    try:
        email = forms.req(form, "email").lower()
        name = forms.req(form, "full_name")
        password = forms.req(form, "password")
    except ValueError as exc:
        return to("/admin/partners/new", str(exc), "error")
    if len(password) < 8:
        return to("/admin/partners/new", "Пароль должен быть не короче 8 символов", "error")

    try:
        async with db.transaction() as conn:
            partner_id = await conn.fetchval(
                """
                INSERT INTO users (email, password_hash, full_name, phone, role, status, region)
                VALUES ($1, $2, $3, $4, 'PARTNER', 'ACTIVE', $5)
                RETURNING id
                """,
                email,
                hash_password(password),
                name,
                forms.get(form, "phone"),
                forms.get(form, "region"),
            )
            await conn.execute("INSERT INTO wallets (user_id) VALUES ($1)", partner_id)
            if forms.get(form, "contract_number"):
                await conn.execute(
                    """
                    INSERT INTO partner_contracts (partner_id, number, signed_at, valid_to, status, file_ref)
                    VALUES ($1, $2, $3, $4, $5, $6)
                    """,
                    partner_id,
                    forms.get(form, "contract_number"),
                    forms.date_(form, "contract_signed_at"),
                    forms.date_(form, "contract_valid_to"),
                    forms.get(form, "contract_status", "ACTIVE"),
                    forms.get(form, "contract_file_ref"),
                )
            await audit(
                user, "partner.create", "users", partner_id, None,
                {"email": email, "full_name": name}, request, conn,
            )
    except Exception as exc:
        return to("/admin/partners/new", f"Не удалось создать партнёра: {exc}", "error")
    return to(f"/admin/partners/{partner_id}", "Партнёр создан")


@router.get("/{partner_id}")
async def partner_detail(request: Request, partner_id: int, user: User = Depends(admin_only)) -> Response:
    partner = await db.fetchrow(
        """
        SELECT u.*, w.balance, w.currency
          FROM users u LEFT JOIN wallets w ON w.user_id = u.id
         WHERE u.id = $1 AND u.role = 'PARTNER'
        """,
        partner_id,
    )
    if partner is None:
        return to("/admin/partners", "Партнёр не найден", "error")

    contracts = await db.fetch(
        "SELECT * FROM partner_contracts WHERE partner_id = $1 ORDER BY signed_at DESC NULLS LAST",
        partner_id,
    )
    employees = await db.fetch(
        "SELECT id, email, full_name, status, permissions FROM users WHERE partner_id = $1 ORDER BY full_name",
        partner_id,
    )
    stations = await db.fetch(
        "SELECT * FROM v_station_overview WHERE partner_id = $1 ORDER BY alarms_count DESC, name",
        partner_id,
    )
    sessions = await db.fetch(
        """
        SELECT cs.id, cs.start_time, cs.total_energy_kwh, cs.total_cost, cs.status, cs.payment_status,
               st.name AS station_name, u.email
          FROM charging_sessions cs
          JOIN stations st ON st.id = cs.station_id
          JOIN users u ON u.id = cs.user_id
         WHERE st.partner_id = $1
         ORDER BY cs.start_time DESC LIMIT 10
        """,
        partner_id,
    )
    revenue_rows = await db.fetch(
        """
        SELECT to_char(date_trunc('day', cs.start_time), 'DD.MM') AS label,
               COALESCE(sum(cs.total_cost), 0) AS value
          FROM charging_sessions cs
          JOIN stations st ON st.id = cs.station_id
         WHERE st.partner_id = $1 AND cs.payment_status = 'PAID'
           AND cs.start_time > now() - interval '30 days'
         GROUP BY 1, date_trunc('day', cs.start_time)
         ORDER BY date_trunc('day', cs.start_time)
        """,
        partner_id,
    )

    return render(
        request,
        "partner_detail.html",
        user=user,
        partner=partner,
        contracts=contracts,
        employees=employees,
        stations=stations,
        sessions=sessions,
        contract_statuses=CONTRACT_STATUSES,
        permission_keys=PERMISSION_KEYS,
        revenue_chart=line_chart(
            [(r["label"], float(r["value"])) for r in revenue_rows], unit="₽", color="#2563eb"
        ) if len(revenue_rows) > 1 else None,
    )


@router.post("/{partner_id}/update")
async def partner_update(request: Request, partner_id: int, user: User = Depends(admin_only)) -> Response:
    form = await request.form()
    old = await db.fetchrow("SELECT * FROM users WHERE id = $1 AND role = 'PARTNER'", partner_id)
    if old is None:
        return to("/admin/partners", "Партнёр не найден", "error")

    try:
        await db.execute(
            """
            UPDATE users
               SET full_name = $2, email = $3, phone = $4, region = $5, status = $6::user_status
             WHERE id = $1
            """,
            partner_id,
            forms.get(form, "full_name"),
            forms.req(form, "email").lower(),
            forms.get(form, "phone"),
            forms.get(form, "region"),
            forms.get(form, "status", "ACTIVE"),
        )
        new_password = forms.get(form, "new_password")
        if new_password:
            if len(new_password) < 8:
                return to(f"/admin/partners/{partner_id}", "Пароль слишком короткий", "error")
            await db.execute(
                "UPDATE users SET password_hash = $2 WHERE id = $1",
                partner_id,
                hash_password(new_password),
            )
    except Exception as exc:
        return to(f"/admin/partners/{partner_id}", f"Не удалось сохранить: {exc}", "error")

    await audit(
        user, "partner.update", "users", partner_id,
        {"email": old["email"], "status": str(old["status"])},
        {"email": forms.get(form, "email"), "status": forms.get(form, "status")},
        request,
    )
    return to(f"/admin/partners/{partner_id}", "Данные партнёра сохранены")


@router.post("/{partner_id}/contracts")
async def contract_add(request: Request, partner_id: int, user: User = Depends(admin_only)) -> Response:
    form = await request.form()
    try:
        number = forms.req(form, "number")
    except ValueError as exc:
        return to(f"/admin/partners/{partner_id}", str(exc), "error")
    contract_id = await db.fetchval(
        """
        INSERT INTO partner_contracts (partner_id, number, signed_at, valid_to, status, file_ref, comment)
        VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING id
        """,
        partner_id,
        number,
        forms.date_(form, "signed_at"),
        forms.date_(form, "valid_to"),
        forms.get(form, "status", "ACTIVE"),
        forms.get(form, "file_ref"),
        forms.get(form, "comment"),
    )
    await audit(user, "contract.create", "partner_contracts", contract_id, None, {"number": number}, request)
    return to(f"/admin/partners/{partner_id}", "Договор добавлен")


@router.post("/{partner_id}/contracts/{contract_id}/status")
async def contract_status(
    request: Request, partner_id: int, contract_id: int, user: User = Depends(admin_only)
) -> Response:
    form = await request.form()
    status = forms.get(form, "status", "ACTIVE")
    await db.execute(
        "UPDATE partner_contracts SET status = $2 WHERE id = $1 AND partner_id = $3",
        contract_id, status, partner_id,
    )
    return to(f"/admin/partners/{partner_id}", f"Статус договора: {status}")


@router.post("/{partner_id}/employees/{employee_id}/permissions")
async def employee_permissions(
    request: Request, partner_id: int, employee_id: int, user: User = Depends(admin_only)
) -> Response:
    form = await request.form()
    import json

    perms = {key: forms.boolean(form, key) for key, _ in PERMISSION_KEYS}
    await db.execute(
        "UPDATE users SET permissions = $3::jsonb WHERE id = $1 AND partner_id = $2",
        employee_id, partner_id, perms,
    )
    await audit(user, "employee.permissions", "users", employee_id, None, perms, request)
    return to(f"/admin/partners/{partner_id}", "Права сотрудника обновлены")
