"""Lambda que copia las tablas de raw a stage con overwrite, sin particiones.

Entrada: la salida del Lambda que resuelve la partición (partition_0..3 y table_partitions). Cada tabla se copia
desde su carpeta raw (año/mes/día/corrida) a {STAGE_PREFIX}/{tabla}/, sin las carpetas de partición.
Las tablas que traen su propia partición en table_partitions ("tabla=2026/11/27/run_06,otra=...") usan esa.

Orden de trabajo, pensado para no dejar stage a medias:
  1. Lista el origen de todas las tablas. Si alguna no tiene archivos, falla sin tocar stage.
  2. Copia los archivos (copia dentro de S3: los datos no pasan por el Lambda).
  3. Borra de stage los archivos de cada tabla que no vienen en la copia nueva (los de la carga anterior).

Variables de entorno: RAW_BUCKET, RAW_PREFIX, RAW_PATH_TEMPLATE, STAGE_BUCKET, STAGE_PREFIX,
SOURCE_REQUIRED_TABLES (separadas por comas) y COPY_WORKERS (opcional, hilos de copia; por defecto 8).
Opcional en la entrada: `tables` (lista) para copiar solo algunas de SOURCE_REQUIRED_TABLES; las demás no se tocan.
La usa la ingesta automática de los archivos manuales, que copia una tabla a la vez cuando llega su archivo.
"""
from __future__ import annotations

import logging
import os
import re
from concurrent.futures import ThreadPoolExecutor
from typing import Dict, List, Mapping, Optional, Sequence, Tuple

LOG = logging.getLogger()
LOG.setLevel(logging.INFO)

SIN_VALOR = "NONE"
CLAVES = ("partition_0", "partition_1", "partition_2", "partition_3")
_RE_NIVELES = (
    re.compile(r"^\d{4}$"),
    re.compile(r"^\d{2}$"),
    re.compile(r"^\d{2}$"),
    re.compile(r"^run_\d+$"),
)
_RE_TABLA = re.compile(r"^[A-Za-z0-9_]{1,128}$")
LOTE_BORRADO = 1000  # máximo de claves por llamada a delete_objects

Particion = Tuple[str, str, str, str]


class CopiaFallida(Exception):
    """La entrada es inválida o alguna tabla no tiene datos de origen."""


def _validar_particion(valores: Sequence[object], origen: str) -> Particion:
    if len(valores) != 4:
        raise CopiaFallida(f"Partición inválida en {origen}: {list(valores)!r}")
    for nivel, valor in enumerate(valores):
        if not isinstance(valor, str) or not _RE_NIVELES[nivel].match(valor):
            raise CopiaFallida(f"Partición inválida en {origen}: {valor!r}")
    return tuple(valores)  # type: ignore[return-value]


def particiones(evento: Optional[Mapping], tablas: Sequence[str]) -> Dict[str, Particion]:
    """Partición de cada tabla: la de referencia o, si la trae, la propia de table_partitions."""
    evento = evento or {}
    referencia = _validar_particion([evento.get(c) for c in CLAVES], "partition_0..3")
    propias: Dict[str, Particion] = {}
    texto = evento.get("table_partitions")
    if isinstance(texto, str) and texto.strip() and texto.strip().upper() != SIN_VALOR:
        for elemento in texto.split(","):
            tabla, separador, valor = elemento.partition("=")
            tabla = tabla.strip()
            if not separador or not _RE_TABLA.match(tabla):
                raise CopiaFallida(f"Valor inválido en table_partitions: {elemento!r}")
            propias[tabla] = _validar_particion(valor.strip().split("/"), f"table_partitions ({tabla})")
    return {t: propias.get(t, referencia) for t in tablas}


def prefijo_origen(prefijo_raw: str, plantilla: str, tabla: str, particion: Particion) -> str:
    """Carpeta de la tabla en raw para su partición exacta, terminada en '/'."""
    if "{p0}/{p1}/{p2}/{p3}" not in plantilla:
        raise ValueError("RAW_PATH_TEMPLATE debe contener {p0}/{p1}/{p2}/{p3}")
    p0, p1, p2, p3 = particion
    relativo = plantilla.format(tabla=tabla, p0=p0, p1=p1, p2=p2, p3=p3).strip("/")
    base = prefijo_raw.strip("/")
    return (f"{base}/{relativo}" if base else relativo) + "/"


def prefijo_destino(prefijo_stage: str, tabla: str) -> str:
    base = prefijo_stage.strip("/")
    return (f"{base}/{tabla}" if base else tabla) + "/"


def listar_claves(s3, bucket: str, prefijo: str) -> List[str]:
    """Claves de los archivos bajo un prefijo (sin los marcadores de carpeta)."""
    claves: List[str] = []
    token = None
    while True:
        parametros = {"Bucket": bucket, "Prefix": prefijo}
        if token:
            parametros["ContinuationToken"] = token
        respuesta = s3.list_objects_v2(**parametros)
        claves += [o["Key"] for o in respuesta.get("Contents", []) if not o["Key"].endswith("/")]
        if not respuesta.get("IsTruncated"):
            return claves
        token = respuesta["NextContinuationToken"]


def borrar_claves(s3, bucket: str, claves: Sequence[str]) -> None:
    for i in range(0, len(claves), LOTE_BORRADO):
        lote = claves[i : i + LOTE_BORRADO]
        respuesta = s3.delete_objects(Bucket=bucket, Delete={"Objects": [{"Key": k} for k in lote], "Quiet": True})
        errores = respuesta.get("Errors") or []
        if errores:
            raise RuntimeError(f"No se pudieron borrar {len(errores)} archivos de stage: {errores[0]}")


def copiar(
    s3,
    raw_bucket: str,
    raw_prefijo: str,
    plantilla: str,
    stage_bucket: str,
    stage_prefijo: str,
    tablas: Sequence[str],
    por_tabla: Mapping[str, Particion],
    hilos: int = 8,
) -> dict:
    if raw_bucket == stage_bucket:
        raise CopiaFallida("RAW_BUCKET y STAGE_BUCKET son el mismo: el borrado de stage podría afectar raw")

    # 1. Origen de todas las tablas, antes de tocar stage.
    plan: Dict[str, List[Tuple[str, str]]] = {}
    resumen: Dict[str, dict] = {}
    sin_datos: List[str] = []
    for tabla in tablas:
        origen = prefijo_origen(raw_prefijo, plantilla, tabla, por_tabla[tabla])
        destino = prefijo_destino(stage_prefijo, tabla)
        claves = listar_claves(s3, raw_bucket, origen)
        if not claves:
            sin_datos.append(f"{tabla} ({origen})")
            continue
        plan[tabla] = [(k, destino + k[len(origen):]) for k in claves]
        resumen[tabla] = {"partition": "/".join(por_tabla[tabla]), "copied": len(claves), "deleted": 0}
    if sin_datos:
        raise CopiaFallida("Sin archivos en raw para las tablas: " + ", ".join(sin_datos))

    # 2. Copia dentro de S3. s3.copy usa copia multipart si el archivo es grande.
    def copiar_uno(par: Tuple[str, str]) -> None:
        origen_clave, destino_clave = par
        s3.copy({"Bucket": raw_bucket, "Key": origen_clave}, stage_bucket, destino_clave)

    todos = [par for pares in plan.values() for par in pares]
    with ThreadPoolExecutor(max_workers=max(1, hilos)) as pool:
        for _ in pool.map(copiar_uno, todos):  # propaga la primera excepción
            pass

    # 3. Borra lo que quedó de la carga anterior.
    for tabla, pares in plan.items():
        nuevas = {destino for _, destino in pares}
        viejas = [k for k in listar_claves(s3, stage_bucket, prefijo_destino(stage_prefijo, tabla)) if k not in nuevas]
        borrar_claves(s3, stage_bucket, viejas)
        resumen[tabla]["deleted"] = len(viejas)
        LOG.info(
            "Tabla %s: %d archivos copiados de %s, %d borrados de stage",
            tabla, len(pares), resumen[tabla]["partition"], len(viejas),
        )

    return {
        "tables": resumen,
        "total_copied": sum(r["copied"] for r in resumen.values()),
        "total_deleted": sum(r["deleted"] for r in resumen.values()),
    }


def _tablas(texto: str) -> List[str]:
    tablas = [t.strip() for t in texto.split(",") if t.strip()]
    if not tablas:
        raise CopiaFallida("SOURCE_REQUIRED_TABLES no tiene tablas")
    for tabla in tablas:
        if not _RE_TABLA.match(tabla):
            raise CopiaFallida(f"Nombre de tabla inválido: {tabla!r}")
    return tablas


def solo_algunas(tablas: List[str], pedidas) -> List[str]:
    """Las tablas de `pedidas` (si viene), que deben estar entre las configuradas."""
    if pedidas in (None, "", []):
        return tablas
    if isinstance(pedidas, str):
        pedidas = [p for p in pedidas.split(",")]
    pedidas = [str(p).strip() for p in pedidas if str(p).strip()]
    fuera = [p for p in pedidas if p not in tablas]
    if fuera or not pedidas:
        raise CopiaFallida(f"Tablas no configuradas en SOURCE_REQUIRED_TABLES: {fuera or pedidas}")
    return pedidas


def handler(evento, contexto=None, s3=None) -> dict:
    if s3 is None:
        import boto3  # disponible en el runtime de Lambda

        s3 = boto3.client("s3")
    tablas = solo_algunas(_tablas(os.environ["SOURCE_REQUIRED_TABLES"]), (evento or {}).get("tables"))
    return copiar(
        s3,
        os.environ["RAW_BUCKET"],
        os.environ.get("RAW_PREFIX", ""),
        os.environ["RAW_PATH_TEMPLATE"],
        os.environ["STAGE_BUCKET"],
        os.environ.get("STAGE_PREFIX", ""),
        tablas,
        particiones(evento, tablas),
        int(os.environ.get("COPY_WORKERS", "8")),
    )
