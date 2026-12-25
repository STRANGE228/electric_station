"""ЛК Администратора: клиенты платформы."""
from __future__ import annotations

from fastapi import APIRouter, Depends, Request
from fastapi.responses import Response

from .. import db, forms
from ..security import User, admin_only, audit, hash_password
from ..templating import render, to

router = APIRouter(prefix="/admin/users", tags=["admin-users"])

AUTH_METHODS = ("EMAIL", "GOOGLE", "APPLE", "TELEGRAM")


@router.get("")
async def users_list(
    request: Request,
    user: User = Depends(admin_only),
    status: str | None = None,
    region: str | None = None,
    q: str | None = None,
) -> Response:
    rows = await db.fetch(
        """
        SELECT u.id, u.email, u.full_name, u.phone, u.status, u.region, u.created_at,
               u.auth_methods, w.balance, w.currency,
               (SELECT COALESCE(p.full_name, p.email)
                  FROM charging_sessions cs
                  JOIN stations st ON st.id = cs.station_id
                  LEFT JOIN users p ON p.id = st.partner_id
                 WHERE cs.user_id = u.id
                 ORDER BY cs.start_time DESC LIMIT 1) AS last_partner,
               (SELECT count(*) FROM charging_sessions cs WHERE cs.user_id = u.id) AS sessions_count,
               COALESCE((SELECT sum(cs.total_cost) FROM charging_sessions cs
                          WHERE cs.user_id = u.id AND cs.payment_status = 'PAID'), 0) AS spent_total
          FROM users u
          LEFT JOIN wallets w ON w.user_id = u.id
         WHERE u.role = 'CLIENT'
           AND ($1::text IS NULL OR u.status::text = $1)
           AND ($2::text IS NULL OR u.region = $2)
           AND ($3::text IS NULL OR u.email ILIKE '%%' || $3 || '%%'
                OR u.full_name ILIKE '%%' || $3 || '%%')
         ORDER BY u.created_at DESC
        """,
        status,
        region,
        q,
    )
    regions = await db.fetch(
        "SELECT DISTINCT region FROM users WHERE role = 'CLIENT' AND region IS NOT NULL ORDER BY 1"
    )
    return render(
        request, "users.html", user=user, users=rows,
        regions=[r["region"] for r in regions],
        filters={"status": status, "region": region, "q": q},
        cabinet="admin",
        list_path="/admin/users",
        xlsx_url=f"/exports/users.xlsx?{request.url.query}",
        csv_url=f"/exports/users.csv?{request.url.query}",
    )


@router.get("/{client_id}")
async def user_detail(request: Request, client_id: int, user: User = Depends(admin_only)) -> Response:
    client = await db.fetchrow(
        """
        SELECT u.*, w.balance, w.currency
          FROM users u LEFT JOIN wallets w ON w.user_id = u.id
         WHERE u.id = $1
        """,
        client_id,
    )
    if client is None:
        return to("/admin/users", "Пользователь не найден", "error")

    sessions = await db.fetch(
        "SELECT * FROM v_session_details WHERE user_id = $1 ORDER BY start_time DESC LIMIT 10",
        client_id,
    )
    transactions = await db.fetch(
        """
        SELECT t.* FROM wallet_transactions t
          JOIN wallets w ON w.id = t.wallet_id
         WHERE w.user_id = $1
         ORDER BY t.created_at DESC LIMIT 10
        """,
        client_id,
    )
    return render(
        request, "user_detail.html", user=user, client=client,
        sessions=sessions, transactions=transactions,
        auth_methods=AUTH_METHODS, cabinet="admin",
        list_path="/admin/users",
        api_path=f"/admin/users/{client_id}",
    )


@router.post("/{client_id}/update")
async def user_update(request: Request, client_id: int, user: User = Depends(admin_only)) -> Response:
    form = await request.form()
    old = await db.fetchrow("SELECT * FROM users WHERE id = $1", client_id)
    if old is None:
        return to("/admin/users", "Пользователь не найден", "error")

    new_password = forms.get(form, "new_password")
    if new_password and len(new_password) < 8:
        return to(f"/admin/users/{client_id}", "Пароль слишком короткий", "error")

    await db.execute(
        """
        UPDATE users
           SET full_name = $2, email = $3, phone = $4, region = $5, status = $6::user_status
         WHERE id = $1
        """,
        client_id,
        forms.get(form, "full_name"),
        forms.req(form, "email").lower(),
        forms.get(form, "phone"),
        forms.get(form, "region"),
        forms.get(form, "status", old["status"]),
    )
    if new_password:
        await db.execute(
            "UPDATE users SET password_hash = $2 WHERE id = $1", client_id, hash_password(new_password)
        )
    await audit(
        user, "user.update", "users", client_id,
        {"status": str(old["status"]), "email": old["email"]},
        {"status": forms.get(form, "status"), "email": forms.get(form, "email")},
        request,
    )
    return to(f"/admin/users/{client_id}", "Данные клиента сохранены")


@router.post("/{client_id}/auth-methods")
async def auth_methods(request: Request, client_id: int, user: User = Depends(admin_only)) -> Response:
    form = await request.form()
    action = forms.get(form, "action", "add")
    method = forms.get(form, "method", "EMAIL")
    if action == "remove":
        await db.execute(
            "UPDATE users SET auth_methods = array_remove(auth_methods, $2) WHERE id = $1",
            client_id, method,
        )
        await audit(user, "user.auth_method.remove", "users", client_id, {"method": method}, None, request)
        return to(f"/admin/users/{client_id}", f"Способ авторизации {method} отвязан")

    await db.execute(
        """
        UPDATE users
           SET auth_methods = (SELECT array_agg(DISTINCT x) FROM unnest(auth_methods || $2::text) AS x)
         WHERE id = $1
        """,
        client_id, method,
    )
    await audit(user, "user.auth_method.add", "users", client_id, None, {"method": method}, request)
    return to(f"/admin/users/{client_id}", f"Способ авторизации {method} привязан")
