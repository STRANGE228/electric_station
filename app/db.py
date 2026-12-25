"""Доступ к PostgreSQL через asyncpg: пул соединений и короткие хелперы."""
from __future__ import annotations

import json
from typing import Any, Iterable, Sequence

import asyncpg

from . import config

_pool: asyncpg.Pool | None = None


async def _init_connection(conn: asyncpg.Connection) -> None:
    # JSONB удобнее отдавать в шаблоны как dict, а не как строку.
    await conn.set_type_codec(
        "jsonb",
        encoder=json.dumps,
        decoder=json.loads,
        schema="pg_catalog",
        format="text",
    )
    await conn.set_type_codec(
        "json",
        encoder=json.dumps,
        decoder=json.loads,
        schema="pg_catalog",
        format="text",
    )


async def connect() -> asyncpg.Pool:
    global _pool
    if _pool is None:
        _pool = await asyncpg.create_pool(
            dsn=config.DATABASE_URL,
            min_size=1,
            max_size=10,
            init=_init_connection,
            command_timeout=30,
        )
    return _pool


def print_connection_hint(exc: Exception) -> None:
    """Понятное сообщение вместо длинного трейсбека asyncpg."""
    line = "=" * 78
    print()
    print(line)
    print("  НЕ УДАЛОСЬ ПОДКЛЮЧИТЬСЯ К POSTGRESQL")
    print(f"  DSN:    {config.safe_dsn()}")
    print(f"  Ошибка: {type(exc).__name__}: {str(exc).splitlines()[0]}")
    print()
    print("  Что проверить по порядку:")
    print("   1. Сервер PostgreSQL запущен и слушает нужный порт:")
    print("        docker compose -f db/docker-compose.yml up -d")
    print("        (или служба postgresql-16 в services.msc)")
    print("   2. База ev_charging создана:")
    print('        psql -U postgres -c "CREATE DATABASE ev_charging"')
    print("   3. Схема и демо-данные загружены:")
    print("        psql -U postgres -d ev_charging -f db/demo_dump.sql")
    print("   4. Пароль и порт совпадают с настройками сервера. Если нет —")
    print("      задайте строку подключения целиком, например в PowerShell:")
    print('        $env:DATABASE_URL = "postgresql://postgres:postgres@127.0.0.1:5432/ev_charging"')
    print("      либо отдельные переменные: PGHOST, PGPORT, PGUSER, PGPASSWORD, PGDATABASE.")
    print()
    print("  Подробнее: app/README.md, раздел «Если приложение не запускается».")
    print(line)
    print()


async def close() -> None:
    global _pool
    if _pool is not None:
        await _pool.close()
        _pool = None


def pool() -> asyncpg.Pool:
    if _pool is None:
        raise RuntimeError("Пул ещё не создан: вызовите await db.connect()")
    return _pool


async def fetch(sql: str, *args: Any) -> list[asyncpg.Record]:
    async with pool().acquire() as conn:
        return await conn.fetch(sql, *args)


async def fetchrow(sql: str, *args: Any) -> asyncpg.Record | None:
    async with pool().acquire() as conn:
        return await conn.fetchrow(sql, *args)


async def fetchval(sql: str, *args: Any) -> Any:
    async with pool().acquire() as conn:
        return await conn.fetchval(sql, *args)


async def execute(sql: str, *args: Any) -> str:
    async with pool().acquire() as conn:
        return await conn.execute(sql, *args)


class transaction:
    """Контекстный менеджер транзакции: `async with db.transaction() as conn:`."""

    def __init__(self) -> None:
        self._ctx = None
        self.conn: asyncpg.Connection | None = None

    async def __aenter__(self) -> asyncpg.Connection:
        self._ctx = pool().acquire()
        self.conn = await self._ctx.__aenter__()
        self._tx = self.conn.transaction()
        await self._tx.start()
        return self.conn

    async def __aexit__(self, exc_type, exc, tb) -> None:
        assert self.conn is not None
        try:
            if exc_type is None:
                await self._tx.commit()
            else:
                await self._tx.rollback()
        finally:
            await self._ctx.__aexit__(exc_type, exc, tb)
