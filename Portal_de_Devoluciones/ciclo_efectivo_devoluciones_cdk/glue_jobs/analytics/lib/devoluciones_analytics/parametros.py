"""Parámetros del job: fecha de corte."""

from __future__ import annotations

import re
from datetime import date

_RE_FECHA = re.compile(r"^(\d{4})-(\d{2})-(\d{2})$")


def fecha_corte_desde_texto(texto: str) -> date:
    """Lee la fecha de corte en formato AAAA-MM-DD. Llega desde la ejecución, así que se valida."""
    coincidencia = _RE_FECHA.match((texto or "").strip())
    if not coincidencia:
        raise ValueError(f"Fecha de corte inválida: {texto!r} (se esperaba AAAA-MM-DD)")
    try:
        return date(*(int(g) for g in coincidencia.groups()))
    except ValueError as exc:
        raise ValueError(f"Fecha de corte inválida: {texto!r} ({exc})") from exc


def fecha_desde_de_texto(texto: str) -> date:
    """Lee la fecha desde la que se incluyen casos del portal (AAAA-MM-DD)."""
    try:
        return fecha_corte_desde_texto(texto)
    except ValueError as exc:
        raise ValueError(str(exc).replace("Fecha de corte", "Fecha desde")) from exc
