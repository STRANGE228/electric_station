"""Платежи и отчёты в ЛК Администратора."""
from __future__ import annotations

from ._finance import build
from ..security import admin_only

router = build(
    prefix="/admin",
    cabinet="admin",
    scope=lambda user: None,
    guards={"payments": admin_only, "reports": admin_only},
)
