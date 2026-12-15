"""Programación del flujo, leída de config/programmer.csv (separador ";").

Cada fila del ambiente actual genera una regla de EventBridge: habilitada con STATUS=a, deshabilitada con STATUS=i.
El nombre de la regla termina en un sufijo derivado del cron (por ejemplo m0-h11); no puede haber dos filas iguales por ambiente.
Columnas:
  CRON_MINUTES, CRON_HOURS, CRON_DAY_OF_MONTH, CRON_MONTH, CRON_DAY_OF_WEEK, CRON_YEAR
               campos del cron de EventBridge, en UTC.
  ENV          ambiente al que aplica la fila (el ENV del .env, por ejemplo QA o PRD).
  STATUS       a (regla habilitada) o i (regla creada pero deshabilitada).

Si DAY_OF_MONTH y DAY_OF_WEEK son ambos "*", el día de la semana se convierte en "?" (EventBridge exige uno de los dos).
"""
from __future__ import annotations

import csv
import re
from dataclasses import dataclass
from pathlib import Path
from typing import List, Optional

RUTA_POR_DEFECTO = Path(__file__).resolve().parent.parent / "config" / "programmer.csv"
SEPARADOR = ";"
COLUMNAS = (
    "CRON_MINUTES", "CRON_HOURS", "CRON_DAY_OF_MONTH", "CRON_MONTH", "CRON_DAY_OF_WEEK", "CRON_YEAR",
    "ENV", "STATUS",
)
_CAMPOS_CRON = COLUMNAS[:6]

_RE_CAMPO = re.compile(r"^[0-9A-Za-z,*/?#-]+$")


class ScheduleError(ValueError):
    """El CSV de programación es inválido."""


@dataclass(frozen=True)
class Programacion:
    cron: str
    activa: bool
    sufijo: str = ""  # identifica la regla; sale del cron (ver _sufijo)


def _token(valor: str) -> str:
    return valor.replace("*", "x").replace("?", "x").replace("/", "s").replace(",", "_").replace("#", "h")


def _sufijo(v: dict, dias: tuple) -> str:
    """Sufijo del nombre de la regla, derivado del cron: m0-h11 (minutos y horas) más los campos que no sean comodín."""
    partes = [f"m{_token(v['CRON_MINUTES'])}", f"h{_token(v['CRON_HOURS'])}"]
    for etiqueta, valor in (("dom", dias[0]), ("mon", v["CRON_MONTH"]), ("dow", dias[1]), ("y", v["CRON_YEAR"])):
        if valor not in ("*", "?"):
            partes.append(f"{etiqueta}{_token(valor)}")
    return "-".join(partes)


def _dias(dia_mes: str, dia_semana: str) -> Optional[tuple]:
    if dia_mes in ("*", "?") and dia_semana in ("*", "?"):
        return "*", "?"
    if dia_mes in ("*", "?"):
        return "?", dia_semana
    if dia_semana in ("*", "?"):
        return dia_mes, "?"
    return None


def cargar_programaciones(env: str, ruta: Optional[Path] = None) -> List[Programacion]:
    """Filas del ambiente indicado, activas o no (las inactivas se crean deshabilitadas). Valida todo el archivo."""
    ruta = Path(ruta) if ruta else RUTA_POR_DEFECTO
    if not ruta.exists():
        raise ScheduleError(f"No existe el archivo de programación: {ruta}")
    with ruta.open(newline="", encoding="utf-8-sig") as f:
        lector = csv.DictReader(f, delimiter=SEPARADOR)
        faltan = [c for c in COLUMNAS if c not in (lector.fieldnames or [])]
        if faltan:
            raise ScheduleError(f"{ruta.name}: faltan columnas {faltan}")
        filas = list(lector)

    errores: List[str] = []
    resultado: List[Programacion] = []
    vistos: dict = {}
    for n, fila in enumerate(filas, start=2):  # la fila 1 es el encabezado
        v = {c: (fila.get(c) or "").strip() for c in COLUMNAS}
        antes = len(errores)

        def err(msg: str) -> None:
            errores.append(f"fila {n}: {msg}")

        for c in _CAMPOS_CRON:
            if not _RE_CAMPO.match(v[c]):
                err(f"{c} inválido ({v[c]!r})")
        if not v["ENV"]:
            err("ENV es obligatorio")
        estado = v["STATUS"].lower()
        if estado not in ("a", "i"):
            err(f"STATUS debe ser a o i ({v['STATUS']!r})")
        dias = _dias(v["CRON_DAY_OF_MONTH"], v["CRON_DAY_OF_WEEK"])
        if dias is None:
            err("CRON_DAY_OF_MONTH y CRON_DAY_OF_WEEK no pueden tener valor los dos; uno debe ser * o ?")
        if len(errores) > antes:
            continue

        if v["ENV"].lower() == env.lower():
            cron = f"cron({v['CRON_MINUTES']} {v['CRON_HOURS']} {dias[0]} {v['CRON_MONTH']} {dias[1]} {v['CRON_YEAR']})"
            sufijo = _sufijo(v, dias)
            if sufijo in vistos:
                errores.append(f"fila {n}: repite el cron de la fila {vistos[sufijo]}")
                continue
            vistos[sufijo] = n
            resultado.append(Programacion(cron, estado == "a", sufijo))

    if errores:
        raise ScheduleError(f"{ruta.name} inválido:\n  - " + "\n  - ".join(errores))
    return resultado
