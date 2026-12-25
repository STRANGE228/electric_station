"""Подготовка базы к работе ЛК: миграции, демо-пароли и атрибуты учётных записей.

Идемпотентно. Запускать после загрузки db/sql/04_seed.sql и после
восстановления demo_dump.sql:

    python -m app.bootstrap
"""
from __future__ import annotations

import asyncio
import sys
from pathlib import Path

sys.path.insert(0, __file__.rsplit("app", 1)[0])

from app import config, db  # noqa: E402
from app.security import hash_password  # noqa: E402

MIGRATIONS = sorted((config.PROJECT_DIR / "db" / "migrations").glob("*.sql"))

STAFF_PERMISSIONS = {
    "dashboard": True, "stations": True, "sessions": True, "tariffs": False,
    "payments": False, "reports": True, "employees": False, "clients": True,
}

REGIONS = {
    "ivanov@example.com": "Москва",
    "petrova@example.com": "Москва",
    "operator@energoset.local": "Московская область",
}

AUTH_METHODS = {
    "ivanov@example.com": ["EMAIL", "GOOGLE"],
    "petrova@example.com": ["EMAIL", "APPLE"],
}

CONTRACTS = [
    (2, "Д-2025/014", -200, 165, "ACTIVE", "contracts/energoset-2025.pdf"),
    (3, "Д-2024/077", -400, -35, "EXPIRED", "contracts/greencharge-2024.pdf"),
]


async def main() -> None:
    await db.connect()
    try:
        for path in MIGRATIONS:
            print(f"миграция: {path.name}")
            await db.execute(path.read_text(encoding="utf-8"))

        # 1. Демо-пароли: заменяем только заглушки, реальные пароли не трогаем.
        demo_hash = hash_password("password")
        replaced = await db.fetch(
            """
            UPDATE users
               SET password_hash = $1
             WHERE password_hash LIKE '$2b$12$demo%'
            RETURNING email
            """,
            demo_hash,
        )
        print(f"демо-пароли обновлены: {len(replaced)}")

        # 2. Регионы и способы авторизации
        for email, region in REGIONS.items():
            await db.execute(
                "UPDATE users SET region = COALESCE(region, $2::varchar) WHERE email = $1",
                email, region,
            )
        for email, methods in AUTH_METHODS.items():
            await db.execute(
                "UPDATE users SET auth_methods = $2::text[] WHERE email = $1 AND auth_methods = '{EMAIL}'",
                email, methods,
            )

        # 3. Права сотрудника партнёра
        await db.execute(
            """
            UPDATE users
               SET permissions = $1::jsonb
             WHERE email = 'operator@energoset.local' AND permissions = '{}'::jsonb
            """,
            STAFF_PERMISSIONS,
        )

        # 4. Договоры партнёров
        for partner_id, number, signed_delta, valid_delta, status, ref in CONTRACTS:
            exists = await db.fetchval(
                "SELECT 1 FROM partner_contracts WHERE partner_id = $1", partner_id
            )
            if not exists:
                await db.execute(
                    """
                    INSERT INTO partner_contracts (partner_id, number, signed_at, valid_to, status, file_ref)
                    VALUES ($1, $2, current_date + $3::int, current_date + $4::int, $5, $6)
                    """,
                    partner_id, number, signed_delta, valid_delta, status, ref,
                )

        counts = await db.fetchrow(
            """
            SELECT (SELECT count(*) FROM users) AS users,
                   (SELECT count(*) FROM stations) AS stations,
                   (SELECT count(*) FROM charging_sessions) AS sessions
            """
        )
        print(f"готово: пользователей {counts['users']}, станций {counts['stations']}, "
              f"сессий {counts['sessions']}")
        print("вход: admin@evcharge.local / password")
    finally:
        await db.close()


if __name__ == "__main__":
    asyncio.run(main())
