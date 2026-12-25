"""Генератор демонстрационных данных для наполнения дашбордов и отчётов.

Создаёт завершённые сессии за последние 30 дней, телеметрию, списания с
кошельков, платежи и OCPP-сообщения. Использует те же триггеры, что и
приложение, поэтому балансы остаются согласованными.

Запуск:  python -m app.demo_data --days 30
"""
from __future__ import annotations

import argparse
import asyncio
import json
import random
import sys
import uuid
from datetime import datetime, timedelta, timezone
from decimal import Decimal

sys.path.insert(0, __file__.rsplit("app", 1)[0])

from app import db  # noqa: E402

random.seed(20261117)

STATUS_WEIGHTS = [("COMPLETED", 0.86), ("FAILED", 0.06), ("CANCELLED", 0.05), ("ACTIVE", 0.03)]
STOP_REASONS = ["EVDisconnected", "Local", "Remote", "EmergencyStop", "PowerLoss"]


def weighted_status() -> str:
    r = random.random()
    acc = 0.0
    for status, weight in STATUS_WEIGHTS:
        acc += weight
        if r <= acc:
            return status
    return "COMPLETED"


async def pick_connectors() -> list[dict]:
    return await db.fetch(
        """
        SELECT c.id, c.station_id, c.connector_type, c.power_kw, ct.tariff_id
          FROM connectors c
          JOIN connector_tariffs ct ON ct.connector_id = c.id AND ct.is_active
          JOIN stations s ON s.id = c.station_id
         WHERE s.status <> 'MAINTENANCE'
        """
    )


async def pick_clients() -> list[dict]:
    return await db.fetch(
        """
        SELECT u.id, w.id AS wallet_id, w.balance
          FROM users u JOIN wallets w ON w.user_id = u.id
         WHERE u.role = 'CLIENT' AND u.partner_id IS NULL AND u.status = 'ACTIVE'
        """
    )


async def main(days: int, per_day: int) -> None:
    await db.connect()
    try:
        connectors = await pick_connectors()
        clients = await pick_clients()
        if not connectors or not clients:
            print("Нет коннекторов или клиентов — сначала загрузите seed")
            return

        tariffs = {r["id"]: r for r in await db.fetch("SELECT * FROM tariffs")}
        created = 0
        now = datetime.now(timezone.utc)

        for day_offset in range(days, 0, -1):
            for _ in range(random.randint(max(1, per_day - 2), per_day + 2)):
                connector = random.choice(connectors)
                client = random.choice(clients)
                tariff = tariffs[connector["tariff_id"]]

                start = now - timedelta(days=day_offset, hours=random.randint(0, 23),
                                        minutes=random.randint(0, 59))
                minutes = random.randint(12, 95)
                end = start + timedelta(minutes=minutes)
                status = weighted_status()
                if status == "ACTIVE":
                    end = None

                power = float(connector["power_kw"] or 22)
                energy = round(random.uniform(3, power * minutes / 60 * 0.85), 3)
                start_meter = round(random.uniform(1000, 40000), 3)
                end_meter = round(start_meter + energy, 3) if end else None

                cost = None
                if end:
                    cost = (
                        Decimal(str(tariff["start_fee"]))
                        + Decimal(str(energy)) * Decimal(str(tariff["price_per_kwh"]))
                        + Decimal(str(minutes)) * Decimal(str(tariff["price_per_minute"]))
                    ).quantize(Decimal("0.01"))
                    if status != "COMPLETED":
                        cost = None

                payment_status = "PAID" if (end and status == "COMPLETED") else (
                    "FAILED" if status == "FAILED" else "PENDING"
                )
                session_id = await db.fetchval(
                    """
                    INSERT INTO charging_sessions
                        (user_id, station_id, connector_id, tariff_id, start_time, end_time, status,
                         start_meter_kwh, end_meter_kwh, total_energy_kwh, total_cost, currency,
                         payment_status, stop_reason)
                    VALUES ($1, $2, $3, $4, $5, $6, $7::session_status, $8, $9, $10, $11, 'RUB',
                            $12::session_payment_status, $13)
                    RETURNING id
                    """,
                    client["id"], connector["station_id"], connector["id"], connector["tariff_id"],
                    start, end, status, start_meter, end_meter, energy if end else None, cost,
                    payment_status, random.choice(STOP_REASONS) if end else None,
                )

                # телеметрия
                points = random.randint(3, 6)
                for i in range(points):
                    ts = start + (end - start) * (i + 1) / (points + 1) if end else start + timedelta(minutes=5 * (i + 1))
                    frac = (i + 1) / (points + 1)
                    await db.execute(
                        """
                        INSERT INTO meter_values (session_id, connector_id, ts, energy_kwh, power_kw,
                                                  voltage, current_a, temperature, raw_payload)
                        VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9::jsonb)
                        ON CONFLICT (session_id, ts) DO NOTHING
                        """,
                        session_id, connector["id"], ts,
                        round(energy * frac, 3) if end else round(random.uniform(1, 5), 3),
                        round(power * random.uniform(0.55, 0.98), 2),
                        round(random.uniform(228, 235), 1),
                        round(random.uniform(30, 180), 1),
                        round(random.uniform(24, 42), 1),
                        {"sampledValue": [{"measurand": "Energy.Active.Import.Register",
                                           "value": round(energy * frac, 3), "unit": "kWh"}]},
                    )

                # списание за успешную сессию
                if cost and payment_status == "PAID":
                    balance = await db.fetchval("SELECT balance FROM wallets WHERE id = $1",
                                                client["wallet_id"])
                    if balance < cost:
                        topup = (Decimal(str(cost)) + Decimal("1500")).quantize(Decimal("0.01"))
                        await db.execute(
                            """
                            INSERT INTO wallet_transactions (wallet_id, type, amount, currency,
                                                             reference_type, reference_id, description)
                            VALUES ($1, 'TOPUP', $2, 'RUB', NULL, NULL, 'Автопополнение')
                            """,
                            client["wallet_id"], topup,
                        )
                    await db.execute(
                        """
                        INSERT INTO wallet_transactions (wallet_id, type, amount, currency,
                                                         reference_type, reference_id, description)
                        VALUES ($1, 'CHARGE', $2, 'RUB', 'session', $3, 'Оплата сессии')
                        """,
                        client["wallet_id"], -cost, session_id,
                    )
                created += 1

            # по одному OCPP-сообщению в день на станцию
            for station in await db.fetch("SELECT id FROM stations ORDER BY id"):
                await db.execute(
                    """
                    INSERT INTO ocpp_messages (station_id, direction, message_type, action, unique_id, payload, created_at)
                    VALUES ($1, 'IN', 'CALL', 'Heartbeat', $2, '{}'::jsonb, $3)
                    """,
                    station["id"], str(uuid.uuid4()),
                    now - timedelta(days=day_offset, hours=random.randint(0, 20)),
                )

        # немного платежей за период
        for client in clients:
            for k in range(3):
                await db.execute(
                    """
                    INSERT INTO payments (user_id, amount, currency, method, status, external_id, created_at)
                    VALUES ($1, $2, 'RUB', $3, 'SUCCESS', $4, $5)
                    """,
                    client["id"],
                    round(random.uniform(500, 3000), 2),
                    random.choice(["CARD", "APPLE_PAY", "GOOGLE_PAY"]),
                    f"demo_{client['id']}_{k}_{random.randint(1000, 9999)}",
                    now - timedelta(days=random.randint(1, days), hours=random.randint(0, 20)),
                )

        print(f"создано сессий: {created}")

        # Демонстрационные аварии: чтобы виджет «Аварии» и фильтр по авариям
        # были не пустыми на защите.
        await db.execute(
            """
            UPDATE connectors SET status = 'FAULTED'
             WHERE id = (SELECT max(id) FROM connectors WHERE status = 'AVAILABLE')
            """
        )
        await db.execute(
            """
            UPDATE stations SET last_heartbeat_at = now() - interval '25 minutes'
             WHERE id = (SELECT min(id) FROM stations)
            """
        )
        print("демо-аварии: неисправный коннектор + просроченный heartbeat")
        print("готово")
    finally:
        await db.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Демо-данные для ЛК")
    parser.add_argument("--days", type=int, default=30)
    parser.add_argument("--per-day", type=int, default=4)
    args = parser.parse_args()
    asyncio.run(main(args.days, args.per_day))
