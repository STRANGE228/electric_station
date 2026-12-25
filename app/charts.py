"""Простые серверные SVG-графики (без внешних JS-библиотек и CDN)."""
from __future__ import annotations

from decimal import Decimal
from html import escape
from typing import Iterable, Sequence

from markupsafe import Markup


def _prepare(points: Sequence[tuple[str, float | Decimal]]) -> list[tuple[str, float]]:
    out: list[tuple[str, float]] = []
    for label, value in points:
        out.append((str(label), float(value or 0)))
    return out


def _nice_max(value: float) -> float:
    if value <= 0:
        return 1.0
    magnitude = 10 ** (len(str(int(value))) - 1)
    for mult in (1, 2, 2.5, 5, 10):
        if value <= magnitude * mult:
            return magnitude * mult
    return magnitude * 10


def empty_chart(text: str = "Нет данных за выбранный период", width: int = 640, height: int = 200) -> Markup:
    return Markup(
        f'<div class="chart-empty" style="height:{height}px">{escape(text)}</div>'
    )


def bar_chart(
    points: Sequence[tuple[str, float | Decimal]],
    width: int = 640,
    height: int = 220,
    color: str = "#3b82f6",
    unit: str = "",
    money: bool = False,
) -> Markup:
    data = _prepare(points)
    if not data:
        return empty_chart(width=width, height=height)

    pad_left, pad_right, pad_top, pad_bottom = 8, 8, 14, 26
    plot_w = width - pad_left - pad_right
    plot_h = height - pad_top - pad_bottom
    vmax = _nice_max(max(v for _, v in data))
    n = len(data)
    step = plot_w / n
    bar_w = max(2.0, step * 0.62)

    parts: list[str] = [
        f'<svg class="chart" viewBox="0 0 {width} {height}" preserveAspectRatio="none" '
        f'role="img" aria-label="Столбчатая диаграмма">'
    ]
    # горизонтальные направляющие
    for frac in (0.0, 0.5, 1.0):
        y = pad_top + plot_h * (1 - frac)
        parts.append(
            f'<line x1="{pad_left}" y1="{y:.1f}" x2="{width - pad_right}" y2="{y:.1f}" '
            f'stroke="#e5e7eb" stroke-width="1"/>'
        )
    for i, (label, value) in enumerate(data):
        h = 0 if vmax == 0 else plot_h * (value / vmax)
        x = pad_left + i * step + (step - bar_w) / 2
        y = pad_top + plot_h - h
        tip = f"{label}: {value:,.0f}".replace(",", " ") if not money else f"{label}: {value:,.2f} ₽".replace(",", " ")
        parts.append(
            f'<rect x="{x:.1f}" y="{y:.1f}" width="{bar_w:.1f}" height="{max(h, 0.8):.1f}" '
            f'rx="2" fill="{color}"><title>{escape(tip)}</title></rect>'
        )
        if n <= 16 or i % max(1, n // 10) == 0:
            parts.append(
                f'<text x="{x + bar_w / 2:.1f}" y="{height - 8}" font-size="9" '
                f'text-anchor="middle" fill="#6b7280">{escape(label)}</text>'
            )
    if unit:
        parts.append(
            f'<text x="{pad_left}" y="{pad_top - 3}" font-size="9" fill="#9ca3af">{escape(unit)}</text>'
        )
    parts.append("</svg>")
    return Markup("".join(parts))


def line_chart(
    points: Sequence[tuple[str, float | Decimal]],
    width: int = 640,
    height: int = 220,
    color: str = "#10b981",
    unit: str = "",
) -> Markup:
    data = _prepare(points)
    if len(data) < 2:
        return bar_chart(points, width=width, height=height, color=color, unit=unit)

    pad_left, pad_right, pad_top, pad_bottom = 10, 10, 16, 26
    plot_w = width - pad_left - pad_right
    plot_h = height - pad_top - pad_bottom
    vmax = _nice_max(max(v for _, v in data))
    vmin = 0.0

    def px(i: int) -> float:
        return pad_left + plot_w * (i / (len(data) - 1))

    def py(v: float) -> float:
        return pad_top + plot_h * (1 - (v - vmin) / (vmax - vmin or 1))

    coords = " ".join(f"{px(i):.1f},{py(v):.1f}" for i, (_, v) in enumerate(data))
    area = f"{pad_left},{pad_top + plot_h} {coords} {pad_left + plot_w},{pad_top + plot_h}"
    gid = f"g{abs(hash(coords)) % 100000}"

    parts = [
        f'<svg class="chart" viewBox="0 0 {width} {height}" preserveAspectRatio="none" role="img" '
        f'aria-label="Линейный график"><defs><linearGradient id="{gid}" x1="0" y1="0" x2="0" y2="1">'
        f'<stop offset="0%" stop-color="{color}" stop-opacity="0.28"/>'
        f'<stop offset="100%" stop-color="{color}" stop-opacity="0.02"/></linearGradient></defs>'
    ]
    for frac in (0.0, 0.5, 1.0):
        y = pad_top + plot_h * (1 - frac)
        parts.append(
            f'<line x1="{pad_left}" y1="{y:.1f}" x2="{width - pad_right}" y2="{y:.1f}" '
            f'stroke="#e5e7eb" stroke-width="1"/>'
        )
    parts.append(f'<polygon points="{area}" fill="url(#{gid})"/>')
    parts.append(
        f'<polyline points="{coords}" fill="none" stroke="{color}" stroke-width="2" '
        f'stroke-linejoin="round" stroke-linecap="round"/>'
    )
    for i, (label, value) in enumerate(data):
        parts.append(
            f'<circle cx="{px(i):.1f}" cy="{py(value):.1f}" r="2.4" fill="#fff" stroke="{color}" stroke-width="1.6">'
            f"<title>{escape(label)}: {value:,.1f}</title></circle>".replace(",", " ")
        )
        if len(data) <= 16 or i % max(1, len(data) // 8) == 0:
            parts.append(
                f'<text x="{px(i):.1f}" y="{height - 8}" font-size="9" text-anchor="middle" '
                f'fill="#6b7280">{escape(label)}</text>'
            )
    if unit:
        parts.append(f'<text x="{pad_left}" y="{pad_top - 4}" font-size="9" fill="#9ca3af">{escape(unit)}</text>')
    parts.append("</svg>")
    return Markup("".join(parts))


def sparkline(values: Iterable[float], width: int = 120, height: int = 28, color: str = "#3b82f6") -> Markup:
    vals = [float(v or 0) for v in values]
    if not vals:
        return Markup("")
    vmax = max(vals) or 1
    step = width / max(1, len(vals) - 1)
    pts = " ".join(
        f"{i * step:.1f},{height - (v / vmax) * (height - 4) - 2:.1f}" for i, v in enumerate(vals)
    )
    return Markup(
        f'<svg viewBox="0 0 {width} {height}" width="{width}" height="{height}">'
        f'<polyline points="{pts}" fill="none" stroke="{color}" stroke-width="1.6"/></svg>'
    )
