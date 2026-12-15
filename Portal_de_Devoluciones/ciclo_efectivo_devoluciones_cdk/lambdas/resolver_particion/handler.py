"""Lambda que resuelve la partición de origen antes de ejecutar el job de Glue.

Recorre en S3 las carpetas de las tablas que usa el flujo (SOURCE_REQUIRED_TABLES) y elige la partición
más reciente: el máximo de (año, mes, día, corrida). La corrida se compara como número: run_18 > run_06 > run_6.

Entrada (opcional): partition_0..partition_3 de la ejecución. Sin entrada, usa el día de hoy en UTC (año, mes y día) y
toma la última corrida de ese día. Si una tabla no tiene datos de hoy, falla. Con entrada, lo que venga fijo se respeta
y lo que falte se busca, siempre en orden: año; año y mes; año, mes y día; o los cuatro (útil para reprocesar un día).

Salida: la partición de referencia (la más reciente entre todas las tablas) y, solo para las tablas cuya última
partición es más antigua, su partición propia (table_partitions). Esas tablas generan un aviso (warnings).
Si una tabla no tiene ninguna partición que cumpla lo pedido, falla: el job no podría leerla.

Variables de entorno: SOURCE_BUCKET, SOURCE_PREFIX, SOURCE_PATH_TEMPLATE, SOURCE_REQUIRED_TABLES (separadas por comas).
"""
from __future__ import annotations

import logging
import os
import re
from datetime import datetime, timezone
from typing import Callable, Dict, List, Optional, Sequence, Tuple

LOG = logging.getLogger()
LOG.setLevel(logging.INFO)

SIN_VALOR = "NONE"  # Glue no acepta argumentos vacíos: así se indica "sin particiones propias".
CLAVES = ("partition_0", "partition_1", "partition_2", "partition_3")
_RE_NIVELES = (
    re.compile(r"^\d{4}$"),
    re.compile(r"^\d{2}$"),
    re.compile(r"^\d{2}$"),
    re.compile(r"^run_\d+$"),
)

Particion = Tuple[str, str, str, str]


class ParticionNoEncontrada(Exception):
    """Alguna tabla no tiene datos para la partición pedida, o la entrada es inválida."""


def orden(particion: Sequence[str]) -> tuple:
    """Clave de comparación: año, mes, día y número de corrida, todos como enteros."""
    anio, mes, dia, corrida = particion
    return int(anio), int(mes), int(dia), int(corrida.split("_", 1)[1])


def particion_fija(evento: Optional[dict]) -> Tuple[str, ...]:
    """Valores fijos de la entrada, en orden. Debe ser un prefijo: año; año y mes; etc."""
    evento = evento or {}
    valores: List[str] = []
    for nivel, clave in enumerate(CLAVES):
        valor = evento.get(clave)
        if valor is None or (isinstance(valor, str) and not valor.strip()):
            break
        if not isinstance(valor, str) or not _RE_NIVELES[nivel].match(valor.strip()):
            raise ParticionNoEncontrada(f"Valor inválido para {clave}: {valor!r}")
        valores.append(valor.strip())
    sobrantes = [c for c in CLAVES[len(valores):] if evento.get(c) not in (None, "")]
    if sobrantes:
        raise ParticionNoEncontrada(
            f"La entrada trae {', '.join(sobrantes)} sin los niveles anteriores. "
            "Se puede fijar el año; el año y el mes; el año, mes y día; o los cuatro valores."
        )
    return tuple(valores)


def fijos_de_la_ejecucion(evento: Optional[dict], ahora: Optional[datetime] = None) -> Tuple[str, ...]:
    """Valores fijos de la entrada o, si no trae ninguno, el día de hoy en UTC (año, mes, día)."""
    fijos = particion_fija(evento)
    if fijos:
        return fijos
    hoy = ahora or datetime.now(timezone.utc)
    return (f"{hoy.year:04d}", f"{hoy.month:02d}", f"{hoy.day:02d}")


def listar_carpetas(s3, bucket: str, prefijo: str) -> List[str]:
    """Nombres de las subcarpetas directas de un prefijo."""
    nombres: List[str] = []
    token = None
    while True:
        parametros = {"Bucket": bucket, "Prefix": prefijo, "Delimiter": "/"}
        if token:
            parametros["ContinuationToken"] = token
        respuesta = s3.list_objects_v2(**parametros)
        nombres += [p["Prefix"][len(prefijo):].strip("/") for p in respuesta.get("CommonPrefixes", [])]
        if not respuesta.get("IsTruncated"):
            return nombres
        token = respuesta["NextContinuationToken"]


def prefijo_tabla(prefijo_origen: str, plantilla: str, tabla: str) -> str:
    """Prefijo S3 de la tabla, hasta antes de {p0}. La plantilla debe contener {p0}/{p1}/{p2}/{p3}."""
    if "{p0}/{p1}/{p2}/{p3}" not in plantilla:
        raise ValueError("SOURCE_PATH_TEMPLATE debe contener {p0}/{p1}/{p2}/{p3}")
    relativo = plantilla.split("{p0}")[0].format(tabla=tabla).lstrip("/")
    base = prefijo_origen.strip("/")
    return f"{base}/{relativo}" if base else relativo


def mejor_particion(s3, bucket: str, prefijo: str, fijos: Sequence[str]) -> Optional[Particion]:
    """Partición más reciente de una tabla que cumpla los valores fijos; None si no hay ninguna.

    Cada carpeta existe solo si tiene archivos adentro, así que elegir el máximo de cada nivel basta.
    Las carpetas con otro formato se ignoran.
    """
    ruta: List[str] = []
    for nivel in range(4):
        actual = prefijo + "".join(f"{v}/" for v in ruta)
        candidatas = {n for n in listar_carpetas(s3, bucket, actual) if _RE_NIVELES[nivel].match(n)}
        if nivel < len(fijos):
            if fijos[nivel] not in candidatas:
                return None
            ruta.append(fijos[nivel])
        else:
            if not candidatas:
                return None
            ruta.append(max(candidatas, key=lambda n: int(n.split("_", 1)[-1])))
    return tuple(ruta)  # type: ignore[return-value]


def resolver(
    s3, bucket: str, prefijo_origen: str, plantilla: str, tablas: Sequence[str], fijos: Sequence[str]
) -> dict:
    mejores: Dict[str, Optional[Particion]] = {}
    for tabla in tablas:
        mejores[tabla] = mejor_particion(s3, bucket, prefijo_tabla(prefijo_origen, plantilla, tabla), fijos)
    pedido = "/".join(fijos) if fijos else "la más reciente"
    sin_datos = [t for t, p in mejores.items() if p is None]
    if sin_datos:
        raise ParticionNoEncontrada(f"Sin datos para {pedido} en las tablas: {', '.join(sin_datos)}")

    referencia = max(mejores.values(), key=orden)
    atrasadas = {t: p for t, p in mejores.items() if p != referencia}
    avisos = [
        f"La tabla {t} no tiene la partición {'/'.join(referencia)}; se copiará su última partición, {'/'.join(p)}."
        for t, p in atrasadas.items()
    ]
    for aviso in avisos:
        LOG.warning(aviso)
    LOG.info("Partición de referencia: %s (%d tablas revisadas)", "/".join(referencia), len(tablas))

    resultado = dict(zip(CLAVES, referencia))
    resultado["table_partitions"] = (
        ",".join(f"{t}={'/'.join(p)}" for t, p in atrasadas.items()) if atrasadas else SIN_VALOR
    )
    resultado["warnings"] = avisos
    resultado["has_warnings"] = bool(avisos)
    resultado["warning_message"] = (
        "Esto es un aviso, no un error: el job se ejecuta de todas formas.\n"
        f"Partición de referencia (la más reciente): {'/'.join(referencia)}\n\n" + "\n".join(avisos)
        if avisos
        else ""
    )
    return resultado


def _tablas(texto: str) -> List[str]:
    tablas = [t.strip() for t in texto.split(",") if t.strip()]
    if not tablas:
        raise ParticionNoEncontrada("SOURCE_REQUIRED_TABLES no tiene tablas")
    return tablas


def handler(evento, contexto=None, s3: Optional[Callable] = None, ahora: Optional[datetime] = None) -> dict:
    if s3 is None:
        import boto3  # disponible en el runtime de Lambda

        s3 = boto3.client("s3")
    return resolver(
        s3,
        os.environ["SOURCE_BUCKET"],
        os.environ.get("SOURCE_PREFIX", ""),
        os.environ["SOURCE_PATH_TEMPLATE"],
        _tablas(os.environ["SOURCE_REQUIRED_TABLES"]),
        fijos_de_la_ejecucion(evento, ahora),
    )
