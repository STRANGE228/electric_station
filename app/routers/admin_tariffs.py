"""Тарифы в ЛК Администратора."""
from __future__ import annotations

from ._tariffs import build
from ..security import admin_only

router = build(
    prefix="/admin/tariffs",
    cabinet="admin",
    guard=admin_only,
    scope=lambda user: None,
    title="Тарифы платформы",
)
